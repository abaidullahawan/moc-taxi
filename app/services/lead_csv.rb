# frozen_string_literal: true

require 'csv'

# The leads page's Import / Export tab.
#
# Leads used the generic export_data / bulk_import_data, which read their
# columns from the table's ImportMapping row. No tenant has one for Lead, so
# the export was a blank file and the import raised on nil. A lead's phone and
# email also live on its Contact, and its statuses on lookup tables, so a raw
# column dump would not round-trip anyway.
#
# The export writes readable columns under the keys LeadIntake reads, so the
# same file imports back: rows with an id update that lead, rows without one go
# through LeadIntake like an API lead (matched by email or phone, else created).
class LeadCsv
  COLUMNS = %w[
    id code name phone email home_phone office_phone address cnic father occupation
    lead_source lead_status client_status deal_type lead_project
    assigned_to_id assigned_to short_details created_at
  ].freeze

  # Columns an import needs at least one of to be a lead file at all.
  IDENTIFYING = %w[id name phone email].freeze

  # Other keys LeadIntake reads, so they are not folded into short_details.
  INTAKE_KEYS = %w[
    first_name last_name comment notes source campaign_name ad_name form_name
    project_name client_type category deal_status extra_data city_id country_id
    lead_source_id lead_status_id client_status_id deal_type_id lead_project_id
  ].freeze

  # Header spellings found in lead lists from other tools, by the column they
  # mean. Headers are compared lower-cased with punctuation as "_", so
  # "Phone Number", "phone-number" and "PHONE_NUMBER" are all phone_number.
  # An alias is used only when the file has no column of the real name, and
  # the first alias present wins; any others stay extra columns.
  HEADER_ALIASES = {
    'name' => %w[full_name client_name customer_name contact_name lead_name person_name
                 business_name company_name restaurant_name shop_name store_name brand_name
                 hotel_name outlet_name title restaurant business company shop store brand
                 hotel outlet clinic school organization organisation firm client customer
                 contact_person person lead],
    'phone' => %w[mobile mobile_number mobile_no phone_number phone_no contact contact_no
                  contact_number cell cell_number cell_no whatsapp whatsapp_number whatsapp_no
                  telephone tel number phone_1 phone1 primary_phone],
    'email' => %w[email_address e_mail mail email_id],
    'home_phone' => %w[home home_number landline landline_number],
    'office_phone' => %w[office office_number work_phone business_phone],
    'address' => %w[full_address street_address location],
    'cnic' => %w[cnic_no cnic_number id_card nic],
    'father' => %w[father_name],
    'occupation' => %w[profession job_title designation],
    'lead_source' => %w[lead_source_name],
    'lead_status' => %w[status deal_stage stage],
    'lead_project' => %w[project],
    'short_details' => %w[details description remarks message],
    'first_name' => %w[firstname given_name],
    'last_name' => %w[lastname surname family_name]
  }.freeze

  KNOWN_KEYS = (COLUMNS + INTAKE_KEYS).to_set.freeze

  # Row-number columns ("No", "Sr #", "S.No"): dropped, not kept as details.
  SERIAL_HEADERS = %w[no sr sr_no s_no sno serial serial_no sl sl_no index row row_no].to_set.freeze

  # Cells that mean "nothing here". Read as data, an email of "—" matched every
  # other row whose email was also "—", and they all merged into one lead.
  PLACEHOLDER = %r{\A(?:[\s\-–—_./\\*?]*|n/?a|none|nil|null|not available|not found|unknown)\z}i

  Result = Struct.new(:created, :updated, :failures, keyword_init: true)

  def self.generate(scope)
    leads = scope.includes(:contact, :lead_source, :lead_status, :client_status, :deal_type, :lead_project)
    # User can sit on another connection, so it is looked up apart from the preload.
    agents = User.where(id: scope.where.not(assigned_to_id: nil).distinct.pluck(:assigned_to_id)).pluck(:id, :name).to_h

    CSV.generate do |csv|
      csv << COLUMNS
      leads.find_each do |lead|
        contact = lead.contact
        csv << [
          lead.id, lead.code, lead.name, contact&.mobile, contact&.email, contact&.home, contact&.office,
          contact&.address, lead.cnic, lead.father, lead.occupation,
          lead.lead_source&.title, lead.lead_status&.title, lead.client_status&.title,
          lead.deal_type&.title, lead.lead_project&.title,
          lead.assigned_to_id, agents[lead.assigned_to_id], lead.short_details,
          lead.created_at&.strftime('%Y-%m-%d %H:%M')
        ]
      end
    end
  end

  # scope: the leads the importer may update; an id outside it is skipped.
  # Returns nil when the file has none of the IDENTIFYING headers.
  def self.import(csv, scope:)
    keys = header_keys(csv.headers)
    return nil if (keys.values.compact & IDENTIFYING).empty? && (keys.values.compact & %w[first_name last_name]).empty?

    result = Result.new(created: 0, updated: 0, failures: [])
    csv.each.with_index(2) do |row, line|
      data = row_data(row, keys)
      next if data.empty?

      if data['id'].present?
        lead = scope.find_by(id: data['id'])
        if lead.nil?
          result.failures << "row #{line}: lead #{data['id']} not found"
        elsif LeadIntake.update(lead, data)
          result.updated += 1
        else
          result.failures << "row #{line}: #{lead.errors.full_messages.to_sentence}"
        end
      else
        intake = LeadIntake.call(data.merge('created_via' => 'CSV import'), with_sys_user: false, count_repeat: false)
        if !intake.success?
          result.failures << "row #{line}: #{intake.errors.to_sentence}"
        elsif intake.lead_created?
          result.created += 1
        else
          result.updated += 1
        end
      end
    end
    result
  end

  PHONE_KEYS = %w[phone home_phone office_phone].freeze

  # Excel stores a mobile typed as 03001234567 as the number 3001234567. A
  # 10-digit number starting with 3 is a Pakistani mobile without its 0, and
  # without it the import cannot match the lead already saved as 0300...
  def self.restore_leading_zero(phone)
    phone.match?(/\A3\d{9}\z/) ? "0#{phone}" : phone
  end

  def self.normalize_header(header)
    header.to_s.strip.downcase.gsub(/[^a-z0-9]+/, '_').gsub(/\A_+|_+\z/, '')
  end

  # { header as in the file => the key LeadIntake reads, nil for an extra
  #   column, or false for a row-number column that is dropped }
  def self.header_keys(headers)
    normalized = Array(headers).index_with { |h| normalize_header(h) }
    present = normalized.values.to_set
    keys = normalized.transform_values do |n|
      if KNOWN_KEYS.include?(n) then n
      elsif n.empty? || SERIAL_HEADERS.include?(n) then false
      end
    end
    # Only our own export pairs id with code. Another tool's "ID" column is
    # its own row number, and reading it as a lead id would overwrite leads.
    keys.transform_values! { |k| k == 'id' ? false : k } unless present.include?('code')

    HEADER_ALIASES.each do |canonical, aliases|
      next if present.include?(canonical) || keys.value?(canonical)

      header = aliases.lazy.map { |a| normalized.key(a) }.find { |h| h && keys[h].nil? }
      keys[header] = canonical if header
    end
    keys
  end

  # A row as LeadIntake data. Columns with no lead field (a scraped list's
  # Website, Rating, Category ...) are appended to short_details as
  # "Header: value" lines rather than dropped.
  def self.row_data(row, keys)
    data = {}
    extras = []
    row.each do |header, value|
      value = value.to_s.strip
      next if value.match?(PLACEHOLDER)

      key = keys[header]
      next if key == false

      # A note in the email or phone column ("ask at counter") is kept as a
      # detail; as contact data it would match other leads with the same note.
      key = nil if key == 'email' && !value.include?('@')
      key = nil if PHONE_KEYS.include?(key) && value.count('0-9') < 5

      if key
        data[key] ||= PHONE_KEYS.include?(key) ? restore_leading_zero(value) : value
      else
        extras << "#{header.to_s.strip}: #{value}"
      end
    end
    return data if data.empty? || extras.empty?

    data['short_details'] = [data['short_details'], *extras].compact.join("\n")
    data
  end
end
