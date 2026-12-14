# frozen_string_literal: true

# Runs one Facebook lead through a LeadFlow: fetch it from the Graph API,
# map its answers to CRM fields (LeadFlow#field_mapping), apply the flow's
# defaults and hand the result to LeadIntake on the flow's tenant database.
# Records the outcome on the LeadFlowRun.
#
# Callers (FacebookLeadJob, LeadFlowSyncJob) run inside ActiveJobTenantLock,
# so switching the tenant with establish_connection here is safe.
class LeadFlowRunner
  MAX_ATTEMPTS = 5

  def initialize(flow)
    @flow = flow
  end

  # lead_json: the Graph lead when the caller already has it (a sync lists
  # them); otherwise it is fetched. Returns the run.
  def process(run, lead_json = nil)
    run.update_columns(attempts: run.attempts + 1, updated_at: Time.current)
    token = @flow.page_access_token
    raise MetaGraph::Error.new('Page access was lost. Open the automation and choose the Page again.', code: 190) if token.blank?

    lead_json ||= MetaGraph.new(token).lead(run.leadgen_id)

    # Before mapping: the City lookup reads the tenant's cities.
    ActiveRecord::Base.establish_connection(@flow.company.to_sym)
    lead_data, answers = build_lead_data(lead_json)
    run.update_columns(answers: answers, form_id: lead_json['form_id'].presence || run.form_id,
                       ad_id: lead_json['ad_id'].presence || run.ad_id,
                       meta: lead_json.slice('ad_name', 'adset_name', 'campaign_name', 'platform', 'is_organic'),
                       lead_created_at: parse_time(lead_json['created_time']))

    # count_repeat: false -- an 'updated' run is already the record that this
    # lead came in again (LeadDuplicates reads it), so LeadIntake must not
    # count it a second time in cms_data['repeats'].
    result = LeadIntake.call(lead_data, with_sys_user: @flow.settings['with_crm_contact'] != false,
                                        count_repeat: false,
                                        pool: @flow.settings['assignment'] != 'none')
    if result.success?
      finish(run, result.lead_created? ? 'created' : 'updated', lead: result.lead)
    else
      finish(run, 'failed', error: result.errors.join(', '))
    end
  rescue MetaGraph::Error => e
    if e.transient? && run.attempts < MAX_ATTEMPTS
      run.update_columns(status: 'queued', error: "#{e.message} (retrying)", updated_at: Time.current)
      FacebookLeadJob.set(wait: (run.attempts**2).minutes).perform_later(run.id)
      run
    else
      finish(run, 'failed', error: e.message)
    end
  rescue StandardError => e
    Rails.logger.error("[LeadFlowRunner] flow #{@flow.id} lead #{run.leadgen_id}: #{e.class}: #{e.message}\n#{Array(e.backtrace).first(6).join("\n")}")
    finish(run, 'failed', error: "#{e.class.name.demodulize}: #{e.message}".truncate(500))
  end

  # [LeadIntake input, answers for the Activity tab].
  def build_lead_data(lead_json)
    labels = @flow.questions.to_h { |q| [q['key'].to_s, q['label'].presence || q['key'].to_s.humanize] }
    fields = Array(lead_json['field_data'])
    qs = fields.map { |f| { 'key' => f['name'].to_s } }
    mapping = @flow.effective_mapping(qs)
    settings = @flow.settings

    data = {}
    details = []
    answers = []
    fields.each do |f|
      key = f['name'].to_s
      raw = Array(f['values']).join(', ').strip
      label = labels[key] || key.humanize
      target = mapping[key]
      answers << { 'key' => key, 'label' => label, 'value' => raw, 'field' => target }
      apply(data, details, target, label, raw)
    end

    # "+ Add field" rows: a question again (one answer into two fields),
    # Facebook's own data about the lead, or a fixed value.
    Array(settings['extras']).each do |extra|
      label, raw = extra_value(extra, fields, labels, lead_json)
      apply(data, details, extra['field'].to_s, label, raw)
    end

    data['name'] = data['name'].presence ||
                   [data['first_name'], data['last_name']].compact_blank.join(' ').presence ||
                   data['phone'].presence || data['email'].presence || 'Facebook lead'
    data['short_details'] = details.join("\n") if details.any?

    # The step's defaults, unless an answer already chose that list value.
    %w[lead_source_id lead_status_id client_status_id deal_type_id lead_project_id].each do |k|
      data[k] = settings[k] if settings[k].present? && data[k].blank?
    end
    data['assigned_to_id'] = settings['assigned_to_id'] if settings['assignment'] == 'user' && settings['assigned_to_id'].present?

    data.merge!(
      'source' => 'Facebook',
      'created_via' => 'Facebook Lead Ads',
      'facebook_lead_id' => lead_json['id'].to_s,
      'form_name' => bmp(@flow.form_name.presence || lead_json['form_id']),
      'campaign_name' => bmp(lead_json['campaign_name']),
      'ad_name' => bmp(lead_json['ad_name'])
    )
    [data.compact_blank, answers]
  end

  private

  # CRM list fields an answer can pick by name: [model, LeadIntake key].
  TITLED = {
    'lead_project' => [LeadProject, 'lead_project_id'], 'deal_type' => [DealType, 'deal_type_id'],
    'lead_source' => [LeadSource, 'lead_source_id'], 'lead_status' => [LeadStatus, 'lead_status_id'],
    'client_status' => [ClientStatus, 'client_status_id']
  }.freeze

  # Puts one value into the LeadIntake input. Anything that has no single
  # home (a second answer for the same field, a list value with no match)
  # goes to short details rather than being lost.
  def apply(data, details, target, label, raw)
    # Most tenant tables are utf8mb3 and reject 4-byte characters (emoji in
    # names, "🏠 Buy" answers) with "Incorrect string value". The Activity
    # tab keeps the original in answers.
    value = bmp(raw)
    return if value.blank? || target.blank? || target == 'ignore'

    case target
    when 'short_details'
      details << "#{label}: #{value}"
    when 'comment'
      data['comment'] = [data['comment'], "#{label}: #{value}"].compact.join("\n")
    when 'city'
      city_id = City.where('LOWER(TRIM(title)) = ?', value.downcase).pick(:id)
      city_id && data['city_id'].blank? ? data['city_id'] = city_id : details << "#{label}: #{value}"
    when *TITLED.keys
      model, key = TITLED[target]
      id = model.where('LOWER(TRIM(title)) = ?', value.downcase).pick(:id)
      id && data[key].blank? ? data[key] = id : details << "#{label}: #{value}"
    else
      data[target].present? ? details << "#{label}: #{value}" : data[target] = value
    end
  end

  # [label, value] of an extra mapping row.
  def extra_value(extra, fields, labels, lead_json)
    source = extra['source'].to_s
    if source == 'fixed'
      [extra['label'].presence || 'Note', extra['value'].to_s]
    elsif source.start_with?('q:')
      key = source.delete_prefix('q:')
      field = fields.find { |f| f['name'].to_s == key }
      [labels[key] || key.humanize, Array(field && field['values']).join(', ')]
    elsif source.start_with?('meta:')
      key = source.delete_prefix('meta:')
      label = LeadFlow::META_SOURCES.to_h[key] || key.humanize
      value = case key
              when 'leadgen_id' then lead_json['id']
              when 'form_name' then @flow.form_name.presence || lead_json['form_id']
              when 'created_time' then parse_time(lead_json['created_time'])&.strftime('%d %b %Y, %-I:%M %p')
              else lead_json[key]
              end
      [label, value.to_s]
    else
      [nil, nil]
    end
  end

  def bmp(text)
    text.to_s.gsub(/[^\u0000-￿]/, '').squeeze(' ').strip.presence
  end

  def finish(run, status, lead: nil, error: nil)
    run.update_columns(status: status, lead_id: lead&.id, lead_name: lead&.name, error: error,
                       finished_at: Time.current, updated_at: Time.current)
    counters = { runs_count: 1 }
    counters[:leads_created_count] = 1 if status == 'created'
    LeadFlow.update_counters(@flow.id, **counters)
    @flow.update_columns(last_run_at: Time.current)
    # The sheet row goes out on its own, so Google being slow or down never
    # holds up (or fails) the CRM lead.
    LeadFlowSheetJob.perform_later(run.id) if run.done? && LeadFlowSheet.enabled?(@flow)
    run
  end

  def parse_time(value)
    Time.zone.parse(value.to_s) if value.present?
  rescue ArgumentError
    nil
  end
end
