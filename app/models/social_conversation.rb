# frozen_string_literal: true

# One person's chat with a company's Page on Messenger, or with its Instagram
# account (channel). customer_id is Meta's id for that person, scoped to the
# Page (PSID) or the Instagram account (IGSID): it is not a phone number, so a
# conversation is linked to a lead by hand (lead_id), never by matching.
#
# Meta's 24-hour rule: a business may reply only within 24 hours of the
# person's last message (last_inbound_at). After that, up to 7 days, only
# with the HUMAN_AGENT tag, which needs its own approval from Meta.
class SocialConversation < SocialRecord
  CHANNELS = %w[messenger instagram].freeze
  REPLY_WINDOW = 24.hours
  HUMAN_AGENT_WINDOW = 7.days

  belongs_to :page, class_name: 'SocialPage', foreign_key: :social_page_id
  has_many :messages, class_name: 'SocialMessage', dependent: :delete_all

  validates :channel, inclusion: { in: CHANNELS }

  scope :for_company, ->(company) { where(company: company) }

  # :open (normal reply), :human_agent (24 h – 7 days, tagged), or :closed.
  def reply_window(now = Time.current)
    return :closed if last_inbound_at.nil?
    return :open if last_inbound_at > now - REPLY_WINDOW
    return :human_agent if last_inbound_at > now - HUMAN_AGENT_WINDOW

    :closed
  end

  def display_name
    name.presence || (username.present? ? "@#{username}" : "#{channel == 'instagram' ? 'Instagram' : 'Facebook'} user")
  end

  def as_row
    window = reply_window
    {
      id: id, channel: channel, name: display_name, username: username, picture: picture_url,
      page_id: social_page_id, page_name: page&.page_name, ig_username: page&.ig_username,
      text: last_text.to_s, from_me: last_from_me, at: last_message_at&.iso8601,
      unread: unread_count, lead_id: lead_id,
      window: window, window_ends_at: window_end(window)&.iso8601
    }
  end

  private

  def window_end(window)
    case window
    when :open then last_inbound_at + REPLY_WINDOW
    when :human_agent then last_inbound_at + HUMAN_AGENT_WINDOW
    end
  end
end
