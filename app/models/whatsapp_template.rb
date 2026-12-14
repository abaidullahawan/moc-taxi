# frozen_string_literal: true

# A saved WhatsApp reply: a ready-made message a company keeps on Settings →
# WhatsApp (WhatsappTemplatesController) and its users pick from the chat
# dock's composer (the templates button, or "/" in an empty message box;
# WhatsappChatsController#templates).
#
# Picking one only fills the message box; nothing is sent until the user
# presses Send, so it can be edited first. The dock fills these placeholders:
#   {name}        the chat's name (the lead's, or as saved on WhatsApp); blank
#                 when only the number is known
#   {first_name}  its first word
#   {my_name}     the user sending
#   {company}     the company's name (PosSetting#brand_name)
#   {date}        today's date
#
# Central database, like WhatsappSetting; `company` is the tenant's
# connection key.
class WhatsappTemplate < ApplicationRecord
  # The central database over utf8mb4, as WhatsappMessage: database.yml
  # connects as 3-byte utf8, which rejects every emoji.
  establish_connection(
    ActiveRecord::Base.configurations.configs_for(env_name: Rails.env, name: 'primary')
                      .configuration_hash.merge(encoding: 'utf8mb4', collation: 'utf8mb4_unicode_ci')
  )

  MAX_PER_COMPANY = 100
  MAX_TITLE = 60
  # The chat dock's limit for a message (WhatsappChatsController::MAX_TEXT).
  MAX_BODY = 4000
  PLACEHOLDERS = {
    '{name}' => 'the customer’s name',
    '{first_name}' => 'their first name',
    '{my_name}' => 'your name',
    '{company}' => 'the company’s name',
    '{date}' => 'today’s date'
  }.freeze

  # The set "Add starter templates" files (.add_starters), for a company to
  # edit into its own. Text in _underscores_ is for the company to fill in.
  STARTERS = [
    ['Greeting', "Assalam o Alaikum {name}! 👋\nThank you for contacting {company}. How can we help you today?"],
    ['Greeting (Urdu)', "Assalam o Alaikum {name}! 👋\n{company} se rabta karne ka shukriya. Hum aap ki kya madad kar sakte hain?"],
    ['Busy, will reply soon', "Thank you for your message, {name}! We are attending to other customers right now and will reply to you shortly. 🙏"],
    ['Price enquiry', "Thank you for asking, {name}! Could you tell me which product (or model) and how many you need? I will send you the best price right away."],
    ['Follow-up', "Hi {name}, just following up on our last conversation. Do you have any questions, or shall we go ahead?\n\n— {my_name}, {company}"],
    ['Follow-up (Urdu)', "{name}, pichli baat cheet ke hawale se rabta kar rahe hain. Koi sawal ho to zaroor batayein, ya hum aage barhein?\n\n— {my_name}, {company}"],
    ['Schedule a call or visit', "Hi {name}, can we set up a call or a visit to discuss this in detail? Please share a day and time that suits you."],
    ['Address and timings', "📍 *{company}*\n_Write your address here_\n\n🕙 Timings: 10am – 8pm, Monday to Saturday\n🗺️ Google Maps: _paste your location link here_"],
    ['Payment details', "You can pay by bank transfer to:\n\n*Bank:* _bank name_\n*Account title:* _account title_\n*Account no. / IBAN:* _number_\n\nPlease send a photo of the receipt here once done. Thank you!"],
    ['Payment reminder', "Dear {name}, this is a gentle reminder that your payment is due. Please let us know once it is done, or if you have any questions. Thank you!\n\n— {company}"],
    ['Order confirmed', "Thank you {name}! ✅ Your order is confirmed. We will let you know as soon as it is dispatched."],
    ['Order dispatched', "Good news, {name}! 🚚 Your order has been dispatched today ({date}). Tracking: _tracking number_"],
    ['Thank you', "Thank you for your business, {name}! 😊 It was a pleasure dealing with you. Message us here anytime you need anything.\n\n— {my_name}, {company}"]
  ].freeze

  validates :company, presence: true
  validates :title, presence: true, length: { maximum: MAX_TITLE },
                    uniqueness: { scope: :company, case_sensitive: false, message: 'is already used by another template' }
  validates :body, presence: true, length: { maximum: MAX_BODY }
  validate :room_for_another, on: :create

  normalizes :title, with: ->(title) { title.to_s.squish }
  normalizes :body, with: ->(body) { body.to_s.gsub("\r\n", "\n").strip }

  scope :for_company, ->(company) { where(company: company.to_s).order(:title) }

  # Files every starter the company does not have yet (by title), and returns
  # how many it added; stops at MAX_PER_COMPANY.
  def self.add_starters(company, user_id: nil)
    have = for_company(company).pluck(:title).map(&:downcase)
    added = 0
    STARTERS.each do |title, body|
      next if have.include?(title.downcase)

      template = new(company: company.to_s, title: title, body: body, created_by_id: user_id, updated_by_id: user_id)
      break unless template.save

      added += 1
    end
    added
  end

  def as_choice
    { id: id, title: title, body: body }
  end

  private

  def room_for_another
    return unless self.class.where(company: company).count >= MAX_PER_COMPANY

    errors.add(:base, "A company can keep at most #{MAX_PER_COMPANY} templates. Delete one first.")
  end
end
