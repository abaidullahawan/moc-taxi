class CallLog < ApplicationRecord
  acts_as_paranoid

  enum call_type: { INCOMING: 0, OUTGOING: 1, MISSED: 2, UNKNOWN: 3 }

  # How the call was made. phone_number is always the other party;
  # own_number the company's side: the agent's SIM (phone, from the mobile
  # app's call log) or the WhatsApp number (whatsapp, WhatsappCallLogJob).
  # A line typed in on the web is manual. nil: logged before 2026-12-10.
  CHANNELS = %w[phone whatsapp manual].freeze
  CHANNEL_LABELS = { 'phone' => 'Phone', 'whatsapp' => 'WhatsApp', 'manual' => 'Entered by hand' }.freeze

  belongs_to :user, optional: true
  belongs_to :sys_user, optional: true
  belongs_to :lead, optional: true

  validates :caller_name, presence: true
  validates :phone_number, presence: true
  validates :channel, inclusion: { in: CHANNELS }, allow_nil: true
  validates :own_number, length: { maximum: 30 }

  has_paper_trail ignore: [:updated_at]

  before_validation :link_to_lead_by_phone, on: :create

  def self.ransackable_attributes(_auth_object = nil)
    %w[id caller_name phone_number own_number channel call_type duration notes called_at user_id sys_user_id lead_id created_at updated_at]
  end

  def self.ransackable_associations(_auth_object = nil)
    %w[user sys_user lead]
  end

  # Normalize a phone string down to its trailing 10 digits so that
  # "+92 300 1234567", "0092-300-1234567" and "03001234567" all match.
  def self.normalize_phone_tail(raw, length: 10)
    digits = raw.to_s.gsub(/\D/, '')
    return nil if digits.length < 7
    digits.last(length)
  end

  # A call came in (or was missed): it went from the other party to us.
  def came_in?
    INCOMING? || MISSED?
  end

  # Who dialled whom: [from, to]. Our side is own_number, or nil when the
  # call was logged without it.
  def from_number
    came_in? ? phone_number : own_number
  end

  def to_number
    came_in? ? own_number : phone_number
  end

  def channel_label
    CHANNEL_LABELS[channel]
  end

  private

  def link_to_lead_by_phone
    return if lead_id.present? || phone_number.blank?

    needle = self.class.normalize_phone_tail(phone_number)
    return if needle.blank?

    # A field often holds several numbers ("3244700044/3334252540\0423...", 17%
    # of leads on aazestate), so the number may sit anywhere in it, not only at
    # the end. Spaces, dashes and brackets are dropped first ("0300 8475140" is
    # one number); a digit right after the match means it is part of a longer
    # number, so that is not a match.
    norm = ->(col) { "REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(#{col}, ' ', ''), '-', ''), '(', ''), ')', ''), '.', '')" }
    match = ->(col) { "#{norm.call(col)} REGEXP :re" }

    contact = Contact
              .where(contactable_type: 'Lead')
              .where.not(contactable_id: nil)
              .where(
                "#{match.call('mobile')} OR #{match.call('home')} OR #{match.call('office')}",
                re: "#{needle}([^0-9]|$)"
              )
              .order(updated_at: :desc)
              .first

    self.lead_id = contact.contactable_id if contact
  end
end
