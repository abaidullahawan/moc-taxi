# frozen_string_literal: true

# Which Facebook leads on a page came in more than once -- the same person
# filling in the form twice, three times... -- for the leads list's duplicate
# pill and popup (leads/partials/_model_object, _duplicates_dialog).
#
# Only Facebook leads are flagged (Facebook/Instagram lead source, or a
# cms_data['facebook_lead_id']). Leads typed in by hand, from WhatsApp, the
# website and so on are never flagged here: staff routinely put their own
# email on those, which made 52 unrelated WhatsApp leads all show "51x".
# (Adding a lead by hand still warns about an existing number: .existing.)
#
# A Facebook lead counts as having come in again in two ways:
#   * another live Facebook lead record has the same phone (last 10 digits, so
#     "0300-1234567" and "+92 300 1234567" match) or the same email -- leads
#     created before LeadIntake matched contacts;
#   * a new submission matched this lead, so no new row was made:
#     - Facebook (Lead Automations): an 'updated' LeadFlowRun for this lead
#       whose leadgen id is not the one the lead was created from. Runs go back
#       to the start of Lead Automations, so this needs no backfill;
#     - Facebook through LeadIntake (Zapier/sheet sync): cms_data['repeats']
#       entries not marked 'counted' => false, recorded since 2026-11-17
#       (LeadIntake#repeats_with_this_one). An entry whose source names
#       something other than Facebook (a website post) is not counted;
#     - before that, the lead's PaperTrail history: an update saved with no
#       user (whodunnit) that changed more than the assignment. Every user edit
#       carries a whodunnit, and the only no-user save besides intake is
#       LeadRouter's reassignment, which only touches assigned_to_id/assigned_at.
#       A resend that changed nothing saved nothing, so it cannot be recovered.
#
#   dups = LeadDuplicates.for(@model_listing, visible_ids: scope)
#   dups[lead.id] # => Group or nil when the lead came in once
#
# A few queries for the whole page, whatever its size.
class LeadDuplicates
  # kind: :lead (its own record) or :repeat (a submission merged into a lead).
  # visible: the viewer may open that lead (staff only see their own leads).
  Entry = Struct.new(:lead_id, :name, :at, :kind, :source, :agent, :current, :visible, keyword_init: true)

  Group = Struct.new(:entries, keyword_init: true) do
    def count
      entries.size
    end

    def records
      entries.count { |e| e.kind == :lead }
    end

    def repeats
      entries.count { |e| e.kind == :repeat }
    end

    # Other Lead rows sharing the phone/email (the current lead is one record).
    def others
      [records - 1, 0].max
    end

    # One line for what happened. With no merged repeats the "arrivals" are
    # really separate lead records, so "came in N times" would misdescribe a
    # Facebook lead that merely shares a number with someone's WhatsApp lead.
    def headline(name = 'This lead')
      "#{name} submitted the Facebook form #{count} times"
    end

    def explanation
      parts = []
      parts << "#{others} other Facebook lead #{others == 1 ? 'record has' : 'records have'} the same phone or email" if others.positive?
      parts << "#{repeats} repeat #{'submission'.pluralize(repeats)} matched an existing lead, so no new row was made" if repeats.positive?
      "#{parts.to_sentence.upcase_first}."
    end
  end

  MAX_MATCHES = 500

  # Lead source titles and repeat sources that mean a Facebook lead form
  # (Meta lead ads also run on Instagram).
  FACEBOOK_SOURCE = /facebook|instagram|\bfb\b|\bmeta\b/i

  # visible_ids: a relation (or array) of the lead ids the viewer may open.
  def self.for(leads, visible_ids: nil)
    new(leads, visible_ids).call
  end

  # A lead that is already in the system, for the "this number is already a
  # lead" check before a new one is saved (leads#check_duplicate, leads#create,
  # Api::LeadsApiController#create).
  Existing = Struct.new(:id, :name, :created_at, :agent_id, :agent, :visible, keyword_init: true)

  # The last 10 digits of a phone, or nil when it has fewer: "0300-1234567"
  # and "+92 300 1234567" both give "3001234567".
  def self.phone_tail(mobile)
    tail = mobile.to_s.gsub(/\D/, '').last(10)
    tail.length == 10 ? tail : nil
  end

  # Live leads that already hold this mobile (last 10 digits) or email, newest
  # first. except_id leaves out the lead being edited.
  def self.existing(mobile: nil, email: nil, except_id: nil, visible_ids: nil, limit: 5)
    tail = phone_tail(mobile)
    email = email.to_s.strip.downcase.presence
    return [] if tail.nil? && email.nil?

    conditions = []
    binds = []
    if tail
      conditions << "#{WhatsappInbox::CRM_MOBILE_SQL} = ?"
      binds << tail
    end
    if email
      conditions << 'LOWER(TRIM(contacts.email)) = ?'
      binds << email
    end

    scope = Contact.where(contactable_type: 'Lead')
                   .joins('INNER JOIN leads ON leads.id = contacts.contactable_id AND leads.deleted_at IS NULL')
                   .where(conditions.join(' OR '), *binds)
    scope = scope.where.not(contactable_id: except_id) if except_id.present?
    rows = scope.order('leads.created_at DESC').limit(limit * 2)
                .pluck('leads.id', 'leads.name', 'leads.created_at', 'leads.assigned_to_id')
                .uniq(&:first).first(limit)
    return [] if rows.empty?

    agents = User.where(id: rows.map(&:last).compact.uniq).pluck(:id, :name).to_h
    ids = rows.map(&:first)
    visible = visible_ids.nil? ? ids : Lead.where(id: ids).where(id: visible_ids).pluck(:id)
    rows.map do |id, name, created_at, agent_id|
      Existing.new(id: id, name: name, created_at: created_at, agent_id: agent_id,
                   agent: agents[agent_id], visible: visible.include?(id))
    end
  end

  def initialize(leads, visible_ids)
    @leads = Array(leads)
    @visible_ids = visible_ids
  end

  def call
    return {} if @leads.empty?

    sources = LeadSource.pluck(:id, :title).to_h
    @facebook_source_ids = sources.select { |_, title| title.to_s.match?(FACEBOOK_SOURCE) }.keys.to_set
    leads = @leads.select { |lead| facebook?(lead.lead_source_id, parse_cms(lead.cms_data)['facebook_lead_id']) }
    return {} if leads.empty?

    own = Contact.where(contactable_type: 'Lead', contactable_id: leads.map(&:id))
                 .pluck(:contactable_id, :mobile, :email)
    keys = own.to_h { |id, mobile, email| [id, keys_for(mobile, email)] }
    tails = keys.values.flat_map { |k| k[:tail] ? [k[:tail]] : [] }.uniq
    emails = keys.values.flat_map { |k| k[:email] ? [k[:email]] : [] }.uniq
    return {} if tails.empty? && emails.empty?

    records = matching_records(tails, emails)
    return {} if records.empty?

    add_history(records, flow_repeats(records), history_repeats(records))

    agents = User.where(id: records.map { |r| r[:agent_id] }.compact.uniq).pluck(:id, :name).to_h
    visible = visible_set(records.map { |r| r[:id] })

    leads.each_with_object({}) do |lead, out|
      k = keys[lead.id]
      next if k.nil?

      group = records.select do |r|
        r[:id] == lead.id || (k[:tail] && r[:tail] == k[:tail]) || (k[:email] && r[:email] == k[:email])
      end
      entries = group.flat_map { |r| entries_for(r, lead.id, agents, sources, visible) }
      next if entries.size < 2

      out[lead.id] = Group.new(entries: entries.sort_by { |e| e.at || Time.at(0) }.reverse)
    end
  end

  private

  def keys_for(mobile, email)
    { tail: self.class.phone_tail(mobile), email: email.to_s.strip.downcase.presence }
  end

  def facebook?(source_id, facebook_lead_id)
    facebook_lead_id.to_s.present? || @facebook_source_ids.include?(source_id)
  end

  # A post merged into a Facebook lead counts unless it says it came from
  # somewhere else ("Website · Contact form").
  def facebook_repeat?(entry)
    entry['facebook_lead_id'].present? || entry['source'].blank? || entry['source'].to_s.match?(FACEBOOK_SOURCE)
  end

  # The phone and the email match are two queries, not one with OR: each is
  # served by its own index on contacts (index_contacts_on_mobile_tail /
  # index_contacts_on_email_key), but MySQL uses neither for the OR and read
  # every lead's contact instead -- 220 ms per leads page on production.
  # The email expression must stay as the index defines it.
  MATCH_COLUMNS = ['leads.id', 'contacts.mobile', 'contacts.email', 'leads.name', 'leads.created_at',
                   'leads.lead_source_id', 'leads.assigned_to_id', 'leads.cms_data'].freeze

  def matching_records(tails, emails)
    lead_contacts = Contact.where(contactable_type: 'Lead')
                           .joins('INNER JOIN leads ON leads.id = contacts.contactable_id AND leads.deleted_at IS NULL')
                           .limit(MAX_MATCHES)
    rows = []
    rows.concat(lead_contacts.where("#{WhatsappInbox::CRM_MOBILE_SQL} IN (?)", tails).pluck(*MATCH_COLUMNS)) if tails.any?
    rows.concat(lead_contacts.where('LOWER(TRIM(contacts.email)) IN (?)', emails).pluck(*MATCH_COLUMNS)) if emails.any?

    rows.uniq(&:first)
        .first(MAX_MATCHES)
        .filter_map do |id, mobile, email, name, created_at, source_id, agent_id, cms|
          cms = parse_cms(cms)
          facebook_lead_id = cms['facebook_lead_id'].to_s.presence
          # A WhatsApp or hand-typed lead sharing the number is a different
          # channel, not the person filling in the form again.
          next unless facebook?(source_id, facebook_lead_id)

          # pluck of a joined column skips the model's time zone conversion.
          { id: id, name: name, created_at: created_at&.in_time_zone, source_id: source_id, agent_id: agent_id,
            facebook_lead_id: facebook_lead_id,
            # logged: every post LeadIntake merged into this lead; repeats: the
            # Facebook ones that count (not a resend of the same row, not a retry).
            logged: (logged = Array(cms['repeats']).select { |r| r.is_a?(Hash) }),
            repeats: logged.reject { |r| r['counted'] == false }.select { |r| facebook_repeat?(r) } }
            .merge(keys_for(mobile, email))
        end
  end

  def parse_cms(cms)
    cms = JSON.parse(cms) if cms.is_a?(String)
    cms.is_a?(Hash) ? cms : {}
  rescue JSON::ParserError
    {}
  end

  # Facebook submissions that matched one of these leads instead of making a
  # new one: { lead_id => [{'at', 'source'}] }. A run for the leadgen the lead
  # was created from is that lead's own arrival (e.g. a "Sync missed leads"
  # run for a lead Zapier had already brought in), not a repeat.
  def flow_repeats(records)
    # LeadFlowRun#company is the full database config key ("production_aazestate"),
    # the same key LeadFlowsController#company_key files runs under. In a request
    # that is request_database_env; elsewhere it is found from the connected
    # database (connection_db_config.name is just "primary").
    tenant = NewLeadAlertJob.tenant_for_database(Lead.connection_db_config.database)
    companies = [ApplicationRecord.request_database_env, ("#{Rails.env}_#{tenant}" if tenant)]
                .compact.map(&:to_s).reject { |c| c == Rails.env.to_s }.uniq
    return {} if companies.empty?

    own = records.to_h { |r| [r[:id], r[:facebook_lead_id]] }
    LeadFlowRun.where(company: companies, lead_id: own.keys, status: 'updated')
               .pluck(:lead_id, :leadgen_id, :lead_created_at, :created_at, :meta, :finished_at)
               .reject { |lead_id, leadgen_id| leadgen_id.to_s == own[lead_id] }
               .group_by(&:first)
               .transform_values do |runs|
                 runs.map do |_, _, lead_created_at, created_at, meta, finished_at|
                   meta = parse_cms(meta)
                   # saved_at: when the lead was updated, to match its PaperTrail save.
                   { 'at' => (lead_created_at || created_at)&.iso8601, 'saved_at' => finished_at&.iso8601,
                     'source' => ['Facebook', meta['campaign_name'].presence || meta['ad_name'].presence].compact.join(' · ') }
                 end
               end
  rescue StandardError => e
    Rails.logger.warn("[LeadDuplicates] Facebook runs not read: #{e.class}: #{e.message}")
    {}
  end

  # Columns a no-user save may change without it being a resend (LeadRouter).
  ROUTING_COLUMNS = %w[assigned_to_id assigned_at board_position updated_at].freeze
  # Saves this close to a known arrival are that arrival (a retry, or the
  # same intake recorded in cms_data/LeadFlowRun as well as PaperTrail).
  SAME_ARRIVAL = 5.minutes

  # Times of no-user lead updates that look like intake resends: { lead_id => [Time] }.
  def history_repeats(records)
    PaperTrail::Version.where(item_type: 'Lead', item_id: records.map { |r| r[:id] },
                              event: 'update', whodunnit: [nil, ''])
                       .pluck(:item_id, :created_at, :object_changes)
                       .select { |_, _, changes| (changed_columns(changes) - ROUTING_COLUMNS).any? }
                       .group_by(&:first)
                       .transform_values { |rows| rows.map { |_, at, _| at }.compact }
  rescue StandardError => e
    Rails.logger.warn("[LeadDuplicates] lead history not read: #{e.class}: #{e.message}")
    {}
  end

  # object_changes is YAML ("lead_project_id:\n- 11\n- 21"); only the
  # top-level keys are needed, and parsing it fully trips on permitted classes.
  def changed_columns(changes)
    changes.to_s.scan(/^([a-z_]+):/).flatten
  end

  # Folds Facebook runs and history saves into each record's repeats, dropping
  # any that is the same arrival as one already known or as the lead's creation.
  def add_history(records, flow, history)
    records.each do |r|
      known = r[:repeats] + Array(flow[r[:id]])
      # Uncounted posts are still arrivals of a known kind: their saves are not
      # older resends either.
      times = (known + r[:logged]).flat_map { |x| [parse_time(x['at']), parse_time(x['saved_at'])] }.compact +
              [r[:created_at]].compact
      Array(history[r[:id]]).sort.each do |at|
        next if times.any? { |t| (t - at).abs < SAME_ARRIVAL }

        known << { 'at' => at.iso8601 }
        times << at
      end
      r[:repeats] = known
    end
  end

  def entries_for(record, current_id, agents, sources, visible)
    base = { lead_id: record[:id], name: record[:name], agent: agents[record[:agent_id]],
             current: record[:id] == current_id, visible: visible.include?(record[:id]) }
    created = Entry.new(**base, at: record[:created_at], kind: :lead, source: sources[record[:source_id]])
    repeats = record[:repeats].map do |r|
      Entry.new(**base, at: parse_time(r['at']), kind: :repeat, source: r['source'].presence)
    end
    [created] + repeats
  end

  def parse_time(value)
    Time.zone.parse(value.to_s)
  rescue ArgumentError
    nil
  end

  def visible_set(ids)
    return ids.to_set if @visible_ids.nil?

    scope = @visible_ids.respond_to?(:where) ? @visible_ids.where(id: ids).pluck(:id) : Array(@visible_ids) & ids
    scope.to_set
  end
end
