# frozen_string_literal: true

# One of a company's WhatsApp numbers, linked to the Evolution API gateway by
# QR code on Settings → WhatsApp (WhatsappConnectionsController). A company
# can link several, e.g. "Sales" and "Accounts", up to MAX_PER_COMPANY.
#
# Which number a user's messages go out from (.pick_for):
#   1. the number they are assigned to (user_ids), if any
#   2. otherwise the company's default number
# That number sends their "Send PDF on WhatsApp" documents and ledgers, and is
# the one their leads' chats are read from in the chat dock. A user assigned
# to a number sees all of its chats (Inbox → WhatsApp) and no other number's;
# super admins and admins (WhatsappChatsController.allowed?) can switch to any number.
#
# A user is on at most one number: assigning them to one takes them off the
# others.
#
# The company's first number keeps the instance name it always had
# (EvolutionApi.instance_name), so a phone linked before this table existed is
# still linked; .for_company files it as the default the first time it is read.
#
# provider: 'evolution' (every number above: QR-linked through the Evolution
# gateway) or 'cloud', an official number on Meta's WhatsApp Cloud API
# (WhatsappCloudApi). A cloud number is added with its phone_number_id,
# waba_id and an access token (stored encrypted, MetaSecret) instead of a QR
# scan; its instance is "cloud-<phone_number_id>", so the message store, live
# updates and read marks, which are all keyed by instance, work unchanged.
# Only companies with WhatsappSetting#cloud_api_enabled may add one (pilot).
#
# auto_leads: with the company's lead mode on "Automatically"
# (WhatsappSetting#auto_leads?), whether a new number's first message to this
# number makes a lead (WhatsappAutoLead). Ticked per number on Settings →
# WhatsApp; true unless someone unticked it.
#
# voice_linked_at: a QR-linked number's calling link (WaVoice), a second
# linked device held by the wa_voice service; set when it is linked, nil when
# calls are off. #voice? numbers ring and call like the official ones.
#
# Central database, like LeadFlow: users is central, and `company` is the
# tenant's connection key (e.g. "production_ews").
class WhatsappNumber < ApplicationRecord
  establish_connection Rails.env.to_sym

  MAX_PER_COMPANY = 10
  PROVIDERS = %w[evolution cloud].freeze

  validates :company, :label, :instance, presence: true
  validates :label, length: { maximum: 60 }
  validates :instance, uniqueness: true
  validates :provider, inclusion: { in: PROVIDERS }
  validates :phone_number_id, :waba_id, presence: true, format: { with: /\A\d{5,32}\z/, message: 'must be the number Meta shows' }, if: :cloud?
  validates :phone_number_id, uniqueness: { message: 'is already added to a company' }, allow_nil: true
  validates :access_token_ciphertext, presence: { message: 'needs the access token' }, if: :cloud?
  validate :within_company_limit, on: :create

  before_save :normalize_user_ids
  after_save :release_users_from_other_numbers
  # The every-page call ringer caches which numbers ring (WhatsappCallRingerHelper).
  after_commit { WhatsappCallRingerHelper.forget(company) }

  scope :for_company_key, ->(company) { where(company: company.to_s) }

  # The company's numbers, default first, then oldest first. Files the
  # company's original instance as its default number when it has none yet.
  def self.for_company(company)
    numbers = for_company_key(company).to_a
    numbers = [create_primary!(company)] if numbers.empty?
    numbers.sort_by { |n| [n.is_default? ? 0 : 1, n.id] }
  end

  # The number a customer wrote to first: the company number of their
  # earliest saved incoming message (WhatsappMessage), or nil when none is
  # saved. That is the number an automatic lead came in on, and the one the
  # lead's chat is read and answered on by default. numbers: the company's
  # (.for_company), to pick from; a removed number is nil.
  def self.came_in_on(company, phones, numbers = for_company_key(company).to_a)
    phones = Array(phones).map(&:to_s).compact_blank.uniq
    return if phones.empty?

    # Evolution replays some messages with a broken timestamp (1970); those
    # are not the first message.
    id, instance = WhatsappMessage.where(company: company.to_s, phone: phones, from_me: false)
                                  .where(sent_at: Time.zone.local(2015)..)
                                  .order(:sent_at, :id).pick(:whatsapp_number_id, :instance)
    numbers.find { |n| n.id == id } || (numbers.find { |n| n.instance == instance } if instance)
  end

  # The number user sends from, out of a company's numbers (.for_company).
  def self.pick_for(numbers, user)
    (user && numbers.find { |n| n.assigned_user_ids.include?(user.id) }) ||
      numbers.find(&:is_default?) || numbers.first
  end

  # A new number's instance: the company's own name plus a random suffix, so
  # a removed number's name is never reused for another phone.
  def self.new_instance_name(company)
    "#{EvolutionApi.instance_name(company)}-#{SecureRandom.hex(3)}"
  end

  def self.create_primary!(company)
    create!(company: company.to_s, label: 'Main number', instance: EvolutionApi.instance_name(company), is_default: true)
  rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid
    # Another request filed it at the same moment.
    for_company_key(company).find_by!(instance: EvolutionApi.instance_name(company))
  end

  # A cloud number's instance: unique per Meta number, never an Evolution name.
  def self.cloud_instance_name(phone_number_id)
    "cloud-#{phone_number_id}"
  end

  # The cloud number the webhook's metadata.phone_number_id belongs to.
  def self.cloud_for(phone_number_id)
    return if phone_number_id.blank?

    find_by(provider: 'cloud', phone_number_id: phone_number_id.to_s)
  end

  def cloud?
    provider == 'cloud'
  end

  # Voice calls through wa_voice (WaVoice): a QR-linked number whose calling
  # link is up. False on a database not migrated yet.
  def voice?
    !cloud? && has_attribute?(:voice_linked_at) && voice_linked_at.present? && WaVoice.enabled?
  end

  # Takes and makes WhatsApp calls in the app (official calling, or wa_voice).
  def calls?
    cloud? || voice?
  end

  def gateway
    cloud? ? WhatsappCloudApi.new(self) : EvolutionApi.new(instance)
  end

  def access_token
    MetaSecret.decrypt(access_token_ciphertext)
  end

  def access_token=(token)
    self.access_token_ciphertext = MetaSecret.encrypt(token.to_s.strip.presence)
  end

  # Two-step verification PIN the number was registered with (WhatsappSignup).
  def pin
    MetaSecret.decrypt(pin_ciphertext)
  end

  def pin=(value)
    self.pin_ciphertext = MetaSecret.encrypt(value.to_s.strip.presence)
  end

  TOKEN_WARN_WITHIN = 10.days

  def token_expired?
    cloud? && token_expires_at.present? && token_expires_at <= Time.current
  end

  # Close enough to its end that renewing has evidently not worked: Settings
  # asks for a reconnect (WhatsappTokenRefreshJob renews from 15 days out).
  def token_expiring?
    cloud? && token_expires_at.present? && token_expires_at <= TOKEN_WARN_WITHIN.from_now
  end

  # Registering on the Cloud API failed; Settings offers "Finish setup".
  def registration_pending?
    cloud? && registration_error.present?
  end

  def assigned_user_ids
    Array(user_ids).map(&:to_i).select(&:positive?).uniq
  end

  # Makes this the company's default, and no other.
  def make_default!
    transaction do
      self.class.for_company_key(company).where.not(id: id).update_all(is_default: false, updated_at: Time.current)
      update!(is_default: true)
    end
  end

  # The phone and WhatsApp name the gateway reports, saved for display so the
  # page can name the number while the gateway is unreachable. info is one of
  # EvolutionApi.instances' values.
  #
  # A 'close' instance (logged out, from here or from the phone) clears it,
  # as Unlink does: Evolution keeps reporting the last owner after a logout,
  # which kept unlinked numbers named by phones no longer on them. Other
  # states ('connecting' during a reconnect) leave it alone.
  def remember_owner(info)
    return unless info
    if info[:state] == 'close'
      update_columns(phone: nil, profile_name: nil, updated_at: Time.current) if phone || profile_name
      return
    end
    return unless info[:phone].present?
    return if phone == info[:phone] && profile_name == info[:profile_name]

    update_columns(phone: info[:phone], profile_name: info[:profile_name], updated_at: Time.current)
  end

  # "Sales (+923001234567)", for messages that name the number.
  def display_name
    phone.present? ? "#{label} (+#{phone})" : label
  end

  private

  def normalize_user_ids
    self.user_ids = assigned_user_ids
  end

  def release_users_from_other_numbers
    ids = assigned_user_ids
    return if ids.empty?

    self.class.for_company_key(company).where.not(id: id).find_each do |other|
      kept = other.assigned_user_ids - ids
      other.update_columns(user_ids: kept, updated_at: Time.current) if kept != other.assigned_user_ids
    end
  end

  def within_company_limit
    return unless self.class.for_company_key(company).count >= MAX_PER_COMPANY

    errors.add(:base, "A company can link at most #{MAX_PER_COMPANY} WhatsApp numbers.")
  end
end
