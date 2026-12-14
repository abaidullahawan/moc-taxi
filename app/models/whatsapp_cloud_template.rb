# frozen_string_literal: true

# A new message template for an official WhatsApp number, before it is sent
# to Meta for approval (WhatsappCloudTemplatesController#create,
# WhatsappCloudApi#create_template). Nothing is stored here: Meta keeps the
# templates and their status, and the list is read back from Meta.
#
# Not WhatsappTemplate: that is the company's saved replies for the chat box.
#
# Checks Meta's rules up front so a refusal reads as a sentence instead of an
# API error:
#   * name: lowercase letters, digits and underscores (typed text is
#     converted: "Order Update" → order_update)
#   * body: at most 1,024 characters; placeholders {{1}}, {{2}}, … numbered
#     from 1 without gaps, not first or last in the text, and each with a
#     sample value (Meta's reviewers read the samples)
#   * footer: optional, at most 60 characters, no placeholders
class WhatsappCloudTemplate
  include ActiveModel::Model

  CATEGORIES = { 'UTILITY' => 'Utility: updates about an order, booking or account',
                 'MARKETING' => 'Marketing: offers, announcements, invitations' }.freeze
  LANGUAGES = { 'en' => 'English', 'en_US' => 'English (US)', 'en_GB' => 'English (UK)',
                'ur' => 'Urdu', 'ar' => 'Arabic', 'hi' => 'Hindi' }.freeze
  MAX_BODY = 1024
  MAX_FOOTER = 60
  PLACEHOLDER = /\{\{\s*(\d+)\s*\}\}/

  attr_accessor :name, :category, :language, :body, :footer
  attr_writer :examples

  validates :name, presence: true, length: { maximum: 512 },
                   format: { with: /\A[a-z0-9_]+\z/, message: 'may only hold lowercase letters, digits and underscores' }
  validates :category, inclusion: { in: CATEGORIES.keys, message: 'must be Utility or Marketing' }
  validates :language, inclusion: { in: LANGUAGES.keys, message: 'is not one of the offered languages' }
  validates :body, presence: true, length: { maximum: MAX_BODY }
  validates :footer, length: { maximum: MAX_FOOTER }
  validate :placeholders_in_order
  validate :footer_without_placeholders

  def initialize(attrs = {})
    super
    self.name = name.to_s.downcase.strip.gsub(/[\s-]+/, '_').gsub(/[^a-z0-9_]/, '').squeeze('_').first(512)
    self.body = body.to_s.strip.gsub("\r\n", "\n")
    self.footer = footer.to_s.squish.presence
  end

  def examples
    Array(@examples).map { |v| v.to_s.squish }
  end

  # The numbers used in the body, in order of first appearance.
  def placeholders
    body.scan(PLACEHOLDER).flatten.map(&:to_i).uniq
  end

  # Meta's components for POST /{waba}/message_templates.
  def components
    body_component = { type: 'BODY', text: body }
    body_component[:example] = { body_text: [examples.first(placeholders.size)] } if placeholders.any?
    list = [body_component]
    list << { type: 'FOOTER', text: footer } if footer
    list
  end

  private

  def placeholders_in_order
    found = placeholders
    return if found.empty?

    errors.add(:body, 'numbers its blanks {{1}}, {{2}}, … from 1 without gaps') unless found.sort == (1..found.size).to_a
    if body.match?(/\A\s*#{PLACEHOLDER}/o) || body.match?(/#{PLACEHOLDER}[\s.!?]*\z/o)
      errors.add(:body, 'cannot start or end with a blank; put some words before and after it')
    end
    return if examples.first(found.size).size == found.size && examples.first(found.size).none?(&:blank?)

    errors.add(:base, "Give a sample value for each of the #{found.size} blanks")
  end

  def footer_without_placeholders
    errors.add(:footer, 'cannot hold blanks') if footer.to_s.match?(PLACEHOLDER)
  end
end
