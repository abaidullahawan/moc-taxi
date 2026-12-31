# frozen_string_literal: true

# Makes a lead for a WhatsApp number that is not in the CRM, on whichever
# tenant database is connected. Used by the WhatsApp inbox's "Create lead"
# button (WhatsappChatsController#make_lead) and by WhatsappLeadJob (new
# numbers, automatically). Only a Lead is made, never a SysUser contact; who
# it goes to is the usual pool assignment (Lead#auto_assign_from_pool).
#
#   result = WhatsappLeadMaker.call('923001234567', name: 'Ali', setting: setting)
#   result.status # :created, :lead (already a lead), :party (a customer or
#                 # supplier has the number), :invalid, :failed
#   result.lead result.error
#
# A number counts as known when a lead or party has it in any format, the match
# every other way in uses too (LeadIntake.contacts_with_phone). Looking it up
# and making the lead happen under LeadPhoneLock, so the button and the
# automatic job cannot both make one.
class WhatsappLeadMaker
  Result = Struct.new(:status, :lead, :error, keyword_init: true) do
    def created?
      status == :created
    end
  end

  # parties: false skips the customer / supplier check (a lead is still never
  # made twice for one number).
  def self.call(phone, name: nil, setting: nil, via: 'WhatsApp', parties: true)
    new(phone, name: name, setting: setting, via: via, parties: parties).call
  end

  # The lead or party whose mobile is this number, leads first.
  def self.known(phone)
    return unless LeadIntake.phone_tail(phone)

    %w[Lead SysUser].each do |type|
      record = LeadIntake.contacts_with_phone(type, phone).limit(5).map(&:contactable).compact.first
      return record if record
    end
    nil
  end

  def initialize(phone, name:, setting:, via:, parties:)
    @phone = WhatsappShare.normalize_phone(phone)
    @name = clean_name(name)
    @setting = setting
    @via = via
    @parties = parties
  end

  def call
    return Result.new(status: :invalid, error: 'That chat has no phone number.') if @phone.blank? || @phone.length < 10

    LeadPhoneLock.hold(@phone) { find_or_create }
  end

  # The chat list caches which numbers are in the CRM (WhatsappChatsController#crm_names);
  # a new lead moves that company's cache on, so the list shows its name.
  def self.crm_changed!(company)
    return if company.blank?

    Sidekiq.redis { |r| r.incr(crm_version_key(company)) }
  rescue StandardError => e
    Rails.logger.warn("[WhatsappLeadMaker] crm version not bumped: #{e.class}: #{e.message}")
  end

  def self.crm_version(company)
    Sidekiq.redis { |r| r.get(crm_version_key(company)) }.to_i
  rescue StandardError
    0
  end

  def self.crm_version_key(company)
    "moc:whatsapp:crm_version:#{company}"
  end

  private

  def find_or_create
    existing = self.class.known(@phone)
    return Result.new(status: :lead, lead: existing) if existing.is_a?(Lead)
    return Result.new(status: :party, error: "+#{@phone} is already a customer or supplier in the CRM.") if existing && @parties

    result = LeadIntake.call(lead_data, with_sys_user: false)
    return Result.new(status: :failed, error: result.errors.to_sentence) unless result.success?

    WhatsappLeadMaker.crm_changed!(@setting&.company)
    Result.new(status: result.lead_created? ? :created : :lead, lead: result.lead)
  end

  def lead_data
    data = {
      name: @name.presence || "+#{@phone}",
      phone: "+#{@phone}",
      source: 'WhatsApp',
      created_via: @via
    }
    if @setting&.lead_source_id.present?
      data[:lead_source_id] = @setting.lead_source_id
    else
      data[:lead_source] = 'WhatsApp' # a LeadSource titled "WhatsApp", if the company has one
    end
    data
  end

  # WhatsApp names are often decorated with emoji, which the tenant
  # connection (3-byte utf8) rejects; anything outside the BMP is dropped.
  def clean_name(name)
    name.to_s.gsub(/[^\u0000-￿]/, '').gsub(/[[:cntrl:]]/, ' ').squeeze(' ').strip.first(100).presence
  end
end
