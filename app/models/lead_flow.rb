# A Lead Automation: Facebook Lead Ads (a Page, optionally one form) → CRM.
#
#   Meta ──leadgen webhook──▶ FacebookLeadsEndpoint ──▶ FacebookLeadJob
#                                  (finds the flows)       ├─ Graph: fetch the lead
#                                                          ├─ field_mapping → LeadIntake
#                                                          └─ LeadFlowRun (history)
#
# The builder at /automations/:id edits three steps, stored here:
#   trigger  page_id / form_id (form_id nil = every form on the page)
#   mapping  field_mapping: { facebook question key => CRM field }
#   action   settings: lead source / status / project / owner for new leads
#
# Central database: Meta's webhook names a Page, so the page has to be looked
# up before any tenant is known. `company` is the tenant's database.yml key.
class LeadFlow < ApplicationRecord
  establish_connection Rails.env.to_sym

  STATUSES = %w[draft active paused].freeze

  # CRM fields a Facebook answer can go to: [key, label, group]. The key is
  # what LeadIntake reads from its input hash.
  CRM_FIELDS = [
    %w[name Full\ name Contact],
    %w[first_name First\ name Contact],
    %w[last_name Last\ name Contact],
    %w[phone Mobile Contact],
    %w[home_phone Home\ phone Contact],
    %w[office_phone Office\ phone Contact],
    %w[email Email Contact],
    %w[address Address Contact],
    %w[city City Contact],
    %w[cnic CNIC Profile],
    %w[occupation Occupation Profile],
    %w[father Father\ name Profile],
    %w[comment Notes Details],
    %w[short_details Short\ details Details],
    # Picked by name: the answer must match the list value's title, e.g. a
    # "Which project?" answer → that LeadProject. No match → short details.
    %w[lead_project Project\ (by\ name) Lists],
    %w[deal_type Deal\ type\ (by\ name) Lists],
    %w[lead_status Deal\ status\ (by\ name) Lists],
    %w[client_status Client\ status\ (by\ name) Lists],
    %w[lead_source Lead\ source\ (by\ name) Lists]
  ].freeze
  CRM_FIELD_KEYS = CRM_FIELDS.map(&:first).freeze

  # Facebook's standard question keys → the CRM field they usually mean.
  # Anything else (custom questions) falls into short_details.
  AUTO_MAP = {
    'full_name' => 'name', 'first_name' => 'first_name', 'last_name' => 'last_name',
    'email' => 'email', 'work_email' => 'email',
    'phone_number' => 'phone', 'work_phone_number' => 'office_phone',
    'street_address' => 'address', 'city' => 'city',
    'job_title' => 'occupation', 'national_id' => 'cnic', 'cnic' => 'cnic'
  }.freeze

  # Facebook's own data about a lead, for "+ Add field" rows.
  META_SOURCES = [
    %w[campaign_name Campaign\ name], %w[adset_name Ad\ set\ name], %w[ad_name Ad\ name],
    %w[form_name Form\ name], %w[platform Platform\ (fb\ /\ ig)], %w[created_time Submitted\ at],
    %w[leadgen_id Facebook\ lead\ ID]
  ].freeze
  MAX_EXTRAS = 30

  DEFAULT_SETTINGS = {
    'lead_source_id' => nil, 'lead_status_id' => nil, 'client_status_id' => nil,
    'deal_type_id' => nil, 'lead_project_id' => nil,
    'assignment' => 'pool', 'assigned_to_id' => nil,
    'with_crm_contact' => true, 'extras' => [],
    # Step 4, Google Sheet (LeadFlowSheet). spreadsheet_* are set only by the
    # create/pick actions, never by a plain settings save.
    'sheet_enabled' => false, 'google_account_id' => nil, 'sheet_tab' => 'Facebook Leads',
    'spreadsheet_id' => nil, 'spreadsheet_name' => nil, 'spreadsheet_url' => nil,
    # Where the builder's canvas draws each node: { node id => [x, y] }.
    # Layout only; empty = the default left-to-right row.
    'node_positions' => {}
  }.freeze

  # Automatic mapping: [CRM field, pattern] tried in order against the
  # question's key and label (lower-cased, punctuation as spaces). The first
  # match wins; nothing matching → short details, so no answer is lost. A
  # second answer for a field already filled, or a city / project / deal type
  # name with no match, also lands in short details (LeadFlowRunner#apply).
  GUESS_RULES = [
    ['cnic', /\b(cnic|nic|national id|id card|identity card)\b/],
    ['email', /\be ?mail\b/],
    ['office_phone', /\b(office|work|business) (phone|number|mobile|contact)\b/],
    ['home_phone', /\b(home phone|home number|landline|ptcl)\b/],
    ['phone', /\b(phone|mobile|cell|cellphone|whats ?app|contact (no|number)|ph no|tel|telephone)\b/],
    ['father', /\b(father|guardian)\b/],
    ['first_name', /\b(first name|given name|fname)\b/],
    ['last_name', /\b(last name|surname|family name|lname)\b/],
    ['lead_project', /\b(project|society|scheme)\b/],
    ['deal_type', /\b(deal type|buy or (rent|sell)|rent or buy|sell or buy|purpose|looking to (buy|rent|sell))\b/],
    ['city', /\b(city|town)\b/],
    ['address', /\b(address|street|sector|location|house (no|number))\b/],
    ['occupation', /\b(occupation|profession|job|designation)\b/],
    ['name', /\bname\b/],
    ['comment', /\b(message|comments?|notes?|remarks|query|requirements?)\b/]
  ].freeze
  NOT_A_PERSON = /\b(company|business|organi[sz]ation|campaign|ad|form|page)\b/

  def self.guess_field(key, label = nil)
    key = key.to_s
    return AUTO_MAP[key] if AUTO_MAP.key?(key)

    text = "#{key} #{label}".downcase.gsub(/[^a-z0-9]+/, ' ').squeeze(' ')
    GUESS_RULES.each do |field, pattern|
      next unless text.match?(pattern)
      next if field == 'name' && text.match?(NOT_A_PERSON)

      return field
    end
    'short_details'
  end
  NODE_IDS = %w[trigger mapping action sheet].freeze
  SHEET_SPREADSHEET_KEYS = %w[spreadsheet_id spreadsheet_name spreadsheet_url].freeze

  belongs_to :facebook_account, optional: true
  has_many :runs, class_name: 'LeadFlowRun', dependent: :delete_all

  validates :company, :name, presence: true
  validates :status, inclusion: { in: STATUSES }

  scope :for_company, ->(company) { where(company: company) }
  scope :active, -> { where(status: 'active') }

  # The active flows a leadgen event for page/form should run. A flow tied to
  # that form wins over the page's catch-all flows, so a page with both does
  # not create every lead twice.
  def self.for_event(page_id, form_id)
    flows = active.where(page_id: page_id.to_s).to_a
    specific = flows.select { |f| f.form_id.present? && f.form_id == form_id.to_s }
    specific.any? ? specific : flows.select { |f| f.form_id.blank? }
  end

  def page_access_token
    MetaSecret.decrypt(page_access_token_ciphertext)
  end

  def page_access_token=(raw)
    self.page_access_token_ciphertext = MetaSecret.encrypt(raw)
  end

  def settings
    DEFAULT_SETTINGS.merge(super || {})
  end

  def field_mapping
    super || {}
  end

  def questions
    super || []
  end

  def active?
    status == 'active'
  end

  # What still stops the flow from being switched on, per step, for the
  # builder's checklist. Empty = ready.
  def setup_issues
    issues = {}
    issues[:trigger] = 'Connect a Facebook account' if facebook_account.nil?
    issues[:trigger] ||= 'Reconnect the Facebook account' if facebook_account&.needs_reconnect?
    issues[:trigger] ||= 'Choose a Facebook Page' if page_id.blank?
    issues[:trigger] ||= 'Page access was lost, choose the Page again' if page_access_token.blank?
    mapped = effective_mapping.values + Array(settings['extras']).map { |e| e['field'] }
    unless mapped.include?('phone') || mapped.include?('email')
      issues[:mapping] = 'Map a phone number or an email'
    end
    issues[:action] = 'Choose who gets the leads' if settings['assignment'] == 'user' && settings['assigned_to_id'].blank?
    if settings['sheet_enabled']
      google = GoogleAccount.for_company(company).find_by(id: settings['google_account_id'])
      issues[:sheet] = if google.nil? then 'Sign in with Google'
                       elsif google.needs_reconnect? then 'Sign in with Google again'
                       elsif settings['spreadsheet_id'].blank? then 'Create or choose a Google Sheet'
                       end
      issues.delete(:sheet) if issues[:sheet].nil?
    end
    issues
  end

  def ready?
    setup_issues.empty?
  end

  # The mapping for questions, filling gaps with AUTO_MAP. Keys the form no
  # longer asks are dropped.
  # { question key => CRM field } as matched automatically (guess_field).
  # Questions arriving at run time that the flow has never seen (`qs` from the
  # lead itself) carry no label, so they are matched by key alone.
  def auto_mapping(qs = questions)
    labels = questions.to_h { |q| [q['key'].to_s, q['label']] }
    qs.to_h { |q| [q['key'].to_s, self.class.guess_field(q['key'], q['label'] || labels[q['key'].to_s])] }
  end

  # { question key => CRM field } used for a lead: the admin's manual choice
  # (field_mapping holds only those) over the automatic match. A flow saved
  # before automatic matching stored every question; those entries simply
  # count as manual choices, so its leads go where they always went.
  def effective_mapping(qs = questions)
    auto_mapping(qs).to_h { |key, guess| [key, field_mapping.key?(key) ? field_mapping[key] : guess] }
  end

  def trigger_label
    return 'Not set up' if page_id.blank?

    form_name.present? ? "#{page_name} · #{form_name}" : "#{page_name} · every form"
  end

  # Leads per day for the last `days`, oldest first, for the card sparkline.
  def daily_counts(days = 14)
    from = (days - 1).days.ago.beginning_of_day
    counts = runs.where(status: %w[created updated], created_at: from..)
                 .group('DATE(created_at)').count
                 .transform_keys { |d| d.to_date }
    (0...days).map { |i| counts.fetch((from + i.days).to_date, 0) }
  end
end
