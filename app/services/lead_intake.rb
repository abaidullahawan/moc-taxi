# frozen_string_literal: true

# Turns one incoming lead (a flat hash) into CRM records: a SysUser contact
# (the /crms list) and a Lead (the leads module), matching an existing one by
# email or phone instead of duplicating it.
#
# Used by POST /api/crm_data_api/create (website forms, the Google Sheet sync)
# and by FacebookLeadJob (Lead Automations), so both paths make identical
# leads. Runs against whichever tenant database is connected.
#
#   result = LeadIntake.call(name: 'Ali', phone: '+923001234567', lead_source_id: 3)
#   result.success? result.lead result.lead_created? result.errors
#
# Keys are read loosely (name / Name, phone / mobile, ...); see the extract_*
# and resolve_* methods for every alias. with_sys_user: false skips the
# SysUser contact.
class LeadIntake
  Result = Struct.new(:sys_user, :lead, :lead_created, :errors, keyword_init: true) do
    def success?
      errors.blank? && lead&.persisted?
    end

    def lead_created?
      lead_created == true
    end
  end

  # count_repeat: false stops a match with an existing lead from being
  # recorded as the lead coming in again (the CSV import: re-importing a file
  # is not the person asking twice).
  # pool: false keeps a new lead out of pool auto-assignment (a Lead
  # Automation set to "Unassigned").
  def self.call(lead_data, with_sys_user: true, count_repeat: true, pool: true)
    new(lead_data, with_sys_user: with_sys_user, count_repeat: count_repeat, pool: pool).call
  end

  # Updates an existing Lead from the same flat hash (the leads CSV import's
  # rows that carry an id). Blank values leave a field as it is. Returns
  # whether it saved; the reasons are on lead.errors.
  def self.update(lead, lead_data)
    new(lead_data, with_sys_user: false).update(lead)
  end

  def update(lead)
    data = @lead_data
    contact_info = extract_contact_info(data)

    lead.assign_attributes(
      {
        name: contact_info[:name],
        cnic: find_value(data, [:cnic, :CNIC, :cnic_number, 'cnic', 'CNIC', 'cnic_number']),
        occupation: find_value(data, [:occupation, :Occupation, :job_title, :JobTitle, 'occupation', 'Occupation', 'job_title', 'JobTitle']),
        father: find_value(data, [:father, :Father, 'father', 'Father'])
      }.compact.merge(lead_association_attributes(data))
    )
    short_details = extract_short_details(data)
    lead.cms_data = (lead.cms_data || {}).merge('short_details' => short_details.to_s) if short_details.present?

    (lead.contact || lead.build_contact).assign_attributes(
      {
        email: contact_info[:email],
        mobile: contact_info[:phone],
        home: find_value(data, [:home_phone, :homePhone, 'home_phone', 'homePhone']),
        office: find_value(data, [:office_phone, :officePhone, 'office_phone', 'officePhone']),
        address: contact_info[:address]
      }.compact
    )

    # The contact is saved with the lead (accepts_nested_attributes_for autosaves it).
    lead.save
  end

  # The last 10 digits of a phone's first number, or nil when it has fewer:
  # "0300-1234567", "+92 300 1234567" and Facebook's "p:+923001234567" are one
  # person, "3001234567".
  def self.phone_tail(phone)
    tail = WhatsappShare.normalize_phone(phone).to_s.last(10)
    tail if tail.length == 10
  end

  # Contacts of `type` ('Lead', 'SysUser') holding this number, newest first.
  # Mobiles are saved in every format, some with several numbers in one field
  # ("03001234567/03217654321"), so they are matched on the number's last 10
  # digits; a number too short for that only matches itself.
  def self.contacts_with_phone(type, phone)
    scope = Contact.where(contactable_type: type).order(id: :desc)
    exact = 'contacts.mobile = :phone OR contacts.home = :phone OR contacts.office = :phone'
    tail = phone_tail(phone)
    return scope.where(exact, phone: phone.to_s) unless tail

    scope.where("#{WhatsappInbox::CRM_DIGITS_SQL} LIKE :tail OR #{exact}", tail: "%#{tail}%", phone: phone.to_s)
  end

  def initialize(lead_data, with_sys_user: true, count_repeat: true, pool: true)
    @lead_data = lead_data.to_h.with_indifferent_access
    @with_sys_user = with_sys_user
    @count_repeat = count_repeat
    @pool = pool
  end

  def call
    LeadPhoneLock.hold(extract_contact_info(@lead_data)[:phone]) { find_or_create }
  end

  private

  def find_or_create
    lead_data = @lead_data
    sys_user = nil
    pos_lead = nil
    failed = nil
    created = false

    ActiveRecord::Base.transaction do
      if @with_sys_user
        sys_user = find_or_create_lead(lead_data)
        unless sys_user.persisted?
          failed = sys_user
          raise ActiveRecord::Rollback
        end
      end

      contact_info = extract_contact_info(lead_data)
      existing = find_existing_pos_lead(contact_info)
      if existing
        pos_lead = apply_pos_lead_associations!(existing, lead_data)
      else
        pos_lead = create_new_pos_lead(lead_data, contact_info)
        created = true
      end
      unless pos_lead.persisted?
        failed = pos_lead
        raise ActiveRecord::Rollback
      end
    end

    ok = pos_lead&.persisted? && (!@with_sys_user || sys_user&.persisted?)
    errors = ok ? [] : ((failed || sys_user || pos_lead)&.errors&.full_messages.presence || ['Unknown error'])
    Result.new(sys_user: sys_user, lead: pos_lead, lead_created: ok && created, errors: errors)
  end

  def find_or_create_lead(lead_data)
    # Extract contact information
    contact_info = extract_contact_info(lead_data)

    # Check for existing lead by email or phone
    existing_user = find_existing_lead(contact_info)
    return existing_user if existing_user

    # Create new lead
    create_new_lead(lead_data, contact_info)
  end

  def extract_contact_info(lead_data)
    {
      email: find_value(lead_data, [:email, :Email, 'email', 'Email']),
      phone: find_value(lead_data, [:phone, :Phone, :mobile, :Mobile, 'phone', 'Phone', 'mobile', 'Mobile']),
      name: find_value(lead_data, [:name, :Name, 'name', 'Name']) || build_name(lead_data),
      first_name: find_value(lead_data, [:first_name, :firstname, :FirstName, 'first_name', 'firstname', 'FirstName']),
      last_name: find_value(lead_data, [:last_name, :lastname, :LastName, 'last_name', 'lastname', 'LastName']),
      address: find_value(lead_data, [:address, :Address, 'address', 'Address']),
      city_id: find_value(lead_data, [:city_id, :cityId, 'city_id', 'cityId']),
      country_id: find_value(lead_data, [:country_id, :countryId, 'country_id', 'countryId'])
    }
  end

  def find_value(data, keys)
    keys.each do |key|
      return data[key] if data[key].present?
    end
    nil
  end

  def build_name(lead_data)
    first_name = find_value(lead_data, [:first_name, :firstname, :FirstName, 'first_name', 'firstname', 'FirstName'])
    last_name = find_value(lead_data, [:last_name, :lastname, :LastName, 'last_name', 'lastname', 'LastName'])

    if first_name.present? || last_name.present?
      "#{first_name} #{last_name}".strip
    else
      nil
    end
  end

  def find_existing_lead(contact_info)
    find_existing_contactable('SysUser', contact_info)
  end

  def find_existing_pos_lead(contact_info)
    find_existing_contactable('Lead', contact_info)
  end

  # The record of `type` whose contact has this email, else this phone in any
  # format (.contacts_with_phone). The phone used to be compared as written,
  # so a WhatsApp lead ("+923001234567") who then sent a website form
  # ("03001234567") became a second lead.
  #
  # The lookup is filtered on contactable_type. It used to take the first
  # Contact with the phone of ANY type and give up unless it was the wanted
  # one: a SysUser and a Lead are created with the same phone, so the SysUser's
  # contact always came first and every repeat submission made a new Lead.
  # A soft-deleted record's contactable is nil, so it is skipped too.
  def find_existing_contactable(type, contact_info)
    scope = Contact.where(contactable_type: type).order(id: :desc)

    if contact_info[:email].present?
      record = scope.where(email: contact_info[:email]).limit(5).map(&:contactable).compact.first
      return record if record
    end

    if contact_info[:phone].present?
      record = self.class.contacts_with_phone(type, contact_info[:phone])
                   .limit(5).map(&:contactable).compact.first
      return record if record
    end

    nil
  end

  def create_new_lead(lead_data, contact_info)
    # Get default user_type for CRM leads
    user_type = UserType.first

    # Generate unique code
    code = generate_unique_code(contact_info[:name])

    # Extract CMS data (source, campaign, etc.)
    cms_data = extract_cms_data(lead_data)

    # Create SysUser
    sys_user = SysUser.new(
      name: contact_info[:name] || 'CRM Lead',
      code: code,
      user_type_id: user_type&.id,
      user_group: determine_user_group(lead_data),
      status: :Active,
      for_crms: true,
      cms_data: cms_data,
      cnic: find_value(lead_data, [:cnic, :CNIC, :cnic_number, 'cnic', 'CNIC', 'cnic_number']),
      occupation: find_value(lead_data, [:phone, :Phone, 'phone', 'Phone']),
      father: find_value(lead_data, [:father, :Father, 'father', 'Father']),
      gst: find_value(lead_data, [:extra_data, :extraData, 'extra_data', 'extraData'])

    )

    # Build contact
    sys_user.build_contact(
      email: contact_info[:email],
      mobile: contact_info[:phone],
      home: find_value(lead_data, [:home_phone, :homePhone, 'home_phone', 'homePhone']),
      office: find_value(lead_data, [:office_phone, :officePhone, 'office_phone', 'officePhone']),
      address: contact_info[:address],
      city_id: contact_info[:city_id],
      country_id: contact_info[:country_id],
      comment: find_value(lead_data, [:comment, :Comment, :notes, :Notes, 'comment', 'Comment', 'notes', 'Notes'])
    )

    # Save and return
    sys_user.save
    sys_user
  end

  def lead_association_attributes(lead_data)
    attrs = {
      lead_source_id: resolve_lead_source_id(lead_data),
      lead_status_id: resolve_lead_status_id(lead_data),
      client_status_id: resolve_client_status_id(lead_data),
      deal_type_id: resolve_deal_type_id(lead_data),
      lead_project_id: resolve_lead_project_id(lead_data)
    }

    assigned_id = parse_optional_id(find_value(lead_data, [:assigned_to_id, :assignedToId, 'assigned_to_id', 'assignedToId']))
    attrs[:assigned_to_id] = assigned_id if assigned_id.present? && User.exists?(id: assigned_id)

    attrs.compact
  end

  # The sheet's extra_data column. Stored on the Lead as cms_data['short_details'],
  # the same key the /crms migrator copies SysUser#gst into.
  def extract_short_details(lead_data)
    find_value(lead_data, [:extra_data, :extraData, :short_details, :shortDetails,
                           'extra_data', 'extraData', 'short_details', 'shortDetails'])
  end

  def apply_pos_lead_associations!(lead, lead_data)
    attrs = lead_association_attributes(lead_data)
    short_details = extract_short_details(lead_data)
    if short_details.present?
      attrs[:cms_data] = (lead.cms_data || {}).merge('short_details' => short_details.to_s)
    end
    if (repeats = repeats_with_this_one(lead, lead_data, attrs[:lead_source_id]))
      attrs[:cms_data] = (attrs[:cms_data] || lead.cms_data || {}).merge('repeats' => repeats)
    end
    pooled = assign_unassigned_repeat_from_pool(lead, attrs)
    return lead if attrs.blank?

    lead.assign_attributes(attrs)
    if pooled
      lead.assignment_source = 'pool'
    elsif attrs[:assigned_to_id].present?
      lead.assignment_source = 'automation'
    end
    if lead.changed? && !lead.save
      Rails.logger.warn(
        "[LeadIntake] Lead #{lead.id} association update failed: #{lead.errors.full_messages.join(', ')}"
      )
    end
    lead
  end

  # A lead that comes in again (the same person sends the Facebook form twice)
  # updates the existing lead rather than creating one, so Lead's
  # after_create pool assignment never runs for it. If that lead is still
  # unassigned, give it to the pool now -- otherwise a repeat that first
  # arrived before the pool existed stayed unassigned for good. Adds
  # assigned_to_id to `attrs`; true when it did. Best-effort, like the
  # create path.
  def assign_unassigned_repeat_from_pool(lead, attrs)
    return false unless @pool
    return false if lead.assigned_to_id.present? || attrs[:assigned_to_id].present?

    pool = Pool.for_lead_project(attrs[:lead_project_id] || lead.lead_project_id)
    assignee_id = pool&.next_assignee_id
    return false if assignee_id.blank?

    attrs[:assigned_to_id] = assignee_id
    true
  rescue StandardError => e
    Rails.logger.error("[LeadIntake] pool assignment for repeat lead #{lead.id} failed: #{e.class} - #{e.message}")
    false
  end

  # Repeats kept per lead; the list's popup shows them all, so keep it bounded.
  MAX_REPEATS = 50
  # A second send this soon after the last one is a retry or a double submit,
  # not the person coming back.
  REPEAT_GAP = 5.minutes

  # cms_data['repeats'] with this submission added, for the leads list's
  # "came in N times" (LeadDuplicates). Every post that lands on an existing
  # lead is logged; one that is not the person coming back is logged with
  # 'counted' => false, so LeadDuplicates can tell this post's own save in
  # the lead's history apart from older, unlogged resends:
  #   * the same Facebook lead id the lead already has -- Zapier's "New or
  #     Updated Spreadsheet Row" trigger re-sending an edited row, or a Zap
  #     replay;
  #   * within REPEAT_GAP of the last post -- a retry or a double submit.
  # The list is an array of hashes, so Lead#lead_cms_data leaves it as stored.
  def repeats_with_this_one(lead, lead_data, source_id)
    return nil unless @count_repeat

    cms = lead.cms_data || {}
    repeats = Array(cms['repeats']).select { |r| r.is_a?(Hash) }
    fb_id = find_value(lead_data, [:facebook_lead_id, :facebookLeadId, :lead_id,
                                   'facebook_lead_id', 'facebookLeadId', 'lead_id']).to_s.presence
    seen_fb = [cms['facebook_lead_id'], *repeats.map { |r| r['facebook_lead_id'] }].map(&:to_s)
    last = repeats.filter_map { |r| Time.zone.parse(r['at'].to_s) rescue nil }.max || lead.created_at
    skip = if fb_id && seen_fb.include?(fb_id) then 'same_facebook_lead'
           elsif last && last > REPEAT_GAP.ago then 'retry'
           end

    source = (source_id && LeadSource.where(id: source_id).pick(:title)).presence ||
             find_value(lead_data, [:source, :Source, :lead_source, :created_via, :createdVia,
                                    'source', 'Source', 'lead_source', 'created_via', 'createdVia'])
    form = find_value(lead_data, [:form_name, :formName, :campaign_name, :campaignName,
                                  'form_name', 'formName', 'campaign_name', 'campaignName'])
    entry = { 'at' => Time.current.iso8601, 'source' => [source, form].compact_blank.join(' · ').presence,
              'facebook_lead_id' => fb_id, 'counted' => (skip ? false : nil), 'skipped' => skip }.compact
    (repeats + [entry]).last(MAX_REPEATS)
  end

  def create_new_pos_lead(lead_data, contact_info)
    code = generate_unique_lead_code(contact_info[:name])
    cms_data = extract_cms_data(lead_data)
    short_details = extract_short_details(lead_data)
    cms_data[:short_details] = short_details.to_s if short_details.present?

    lead = Lead.new(
      {
        name: contact_info[:name].presence || 'API Lead',
        code: code,
        cnic: find_value(lead_data, [:cnic, :CNIC, :cnic_number, 'cnic', 'CNIC', 'cnic_number']),
        occupation: find_value(lead_data, [:occupation, :Occupation, :job_title, :JobTitle, 'occupation', 'Occupation', 'job_title', 'JobTitle']),
        father: find_value(lead_data, [:father, :Father, 'father', 'Father']),
        cms_data: cms_data
      }.merge(lead_association_attributes(lead_data))
    )

    lead.build_contact(
      email: contact_info[:email],
      mobile: contact_info[:phone],
      home: find_value(lead_data, [:home_phone, :homePhone, 'home_phone', 'homePhone']),
      office: find_value(lead_data, [:office_phone, :officePhone, 'office_phone', 'officePhone']),
      address: contact_info[:address],
      city_id: contact_info[:city_id],
      country_id: contact_info[:country_id],
      comment: find_value(lead_data, [:comment, :Comment, :notes, :Notes, 'comment', 'Comment', 'notes', 'Notes'])
    )

    lead.skip_pool_assignment = !@pool
    # An assignee sent with the lead (a Lead Automation's "Who gets the lead",
    # an intake API caller): the hand-off is the automation's, not a person's.
    lead.assignment_source = 'automation' if lead.assigned_to_id.present?
    lead.save
    lead
  end

  def parse_optional_id(val)
    return nil if val.blank?

    i = val.to_i
    i.positive? ? i : nil
  end

  def resolve_lead_source_id(data)
    resolve_titled_id(
      LeadSource, data, :lead_source_id,
      %i[lead_source lead_source_name LeadSource lead_source_title source],
      code_keys: %i[lead_source_code source_code LeadSourceCode]
    )
  end

  def resolve_lead_status_id(data)
    resolve_titled_id(
      LeadStatus, data, :lead_status_id,
      %i[lead_status lead_status_name LeadStatus lead_status_title],
      code_keys: %i[lead_status_code status_code LeadStatusCode]
    )
  end

  def resolve_client_status_id(data)
    resolve_titled_id(
      ClientStatus, data, :client_status_id,
      %i[client_status client_status_name ClientStatus client_status_title],
      code_keys: %i[client_status_code ClientStatusCode]
    )
  end

  def resolve_deal_type_id(data)
    resolve_titled_id(
      DealType, data, :deal_type_id,
      %i[deal_type deal_type_name DealType deal_type_title],
      code_keys: %i[deal_type_code DealTypeCode]
    )
  end

  def resolve_lead_project_id(data)
    resolve_titled_id(
      LeadProject, data, :lead_project_id,
      %i[lead_project lead_project_name project_name LeadProject lead_project_title],
      code_keys: %i[lead_project_code project_code LeadProjectCode]
    )
  end

  def resolve_titled_id(model_class, data, id_key, title_keys, code_keys: nil)
    raw = find_value(data, [id_key, id_key.to_s, id_key.to_s.camelize(:lower)].uniq)
    if raw.present? && raw.to_s.match?(/\A\d+\z/)
      id = raw.to_i
      return id if model_class.exists?(id: id)
    end

    title = find_value(data, title_keys)
    if title.present?
      tid = model_class.where('LOWER(TRIM(title)) = ?', title.to_s.downcase.strip).pick(:id)
      return tid if tid.present?
    end

    if code_keys.present?
      code = find_value(data, code_keys)
      if code.present?
        cid = model_class.where('LOWER(TRIM(code)) = ?', code.to_s.downcase.strip).pick(:id)
        return cid if cid.present?
      end
    end

    nil
  end

  def extract_cms_data(lead_data)
    {
      source: find_value(lead_data, [:source, :Source, :lead_source, 'source', 'Source', 'lead_source']) || 'API',
      lead_source: find_value(lead_data, [:lead_source, :LeadSource, 'lead_source', 'LeadSource']),
      campaign_name: find_value(lead_data, [:campaign_name, :campaignName, :campaign, 'campaign_name', 'campaignName', 'campaign']),
      ad_name: find_value(lead_data, [:ad_name, :adName, :ad, 'ad_name', 'adName', 'ad']),
      form_name: find_value(lead_data, [:form_name, :formName, :form, 'form_name', 'formName', 'form']),
      facebook_lead_id: find_value(lead_data, [:facebook_lead_id, :facebookLeadId, :lead_id, 'facebook_lead_id', 'facebookLeadId', 'lead_id']),
      hubspot_contact_id: find_value(lead_data, [:hubspot_contact_id, :hubspotContactId, 'hubspot_contact_id', 'hubspotContactId']),
      created_via: find_value(lead_data, [:created_via, :createdVia, 'created_via', 'createdVia']) || 'API',
      project_name: find_value(lead_data, [:project_name, :projectName, 'project_name', 'projectName']),
      client_type: find_value(lead_data, [:client_type, :clientType, 'client_type', 'clientType']),
      client_status: find_value(lead_data, [:client_status, :clientStatus, 'client_status', 'clientStatus']),
      category: find_value(lead_data, [:category, :Category, 'category', 'Category']),
      deal_status: find_value(lead_data, [:deal_status, :dealStatus, 'deal_status', 'dealStatus'])
    }.compact
  end

  def determine_user_group(lead_data)
    user_group = find_value(lead_data, [:user_group, :userGroup, 'user_group', 'userGroup'])

    if user_group.present?
      # Try to match enum value
      user_group_str = user_group.to_s.downcase.camelize
      return user_group_str if SysUser.user_groups.keys.include?(user_group_str)
    end

    :Customer # Default to Customer
  end

  def generate_unique_code(name)
    base_code = if name.present?
                  # Use first 3 letters of name
                  name.gsub(/[^a-zA-Z0-9]/, '').first(3).upcase
                else
                  'CRM'
                end

    # One query, not one per number tried (FirstFreeCode). Same scope as the
    # SysUser.exists? loop it replaces: archived customers are not counted.
    FirstFreeCode.call(SysUser.all, base_code)
  end

  def generate_unique_lead_code(name)
    Lead.generate_code(name)
  end
end
