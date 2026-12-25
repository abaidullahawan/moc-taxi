# frozen_string_literal: true

# A WhatsApp message written now to be sent later, from the chat dock's clock
# button (WhatsappScheduling). One message to one chat, sent by
# WhatsappScheduledMessagesJob from the number the chat is on.
#
# status:
#   scheduled  waiting for send_at
#   sending    claimed by the job; for the moment of the send only
#   sent       went out (message_id, sent_at)
#   replied    not sent: the customer wrote first (cancel_on_reply)
#   cancelled  not sent: someone cancelled it (cancelled_by_id)
#   failed     not sent, and error says why
#
# replied and failed ones stay on the chat for SHOWN_FOR, or until someone
# dismisses them (dismissed_at), so a message that never went is noticed.
#
# Every change of status is an UPDATE that names the status it starts from
# (#move), so of the job, the webhook and a user clicking Cancel at the same
# moment exactly one wins, and nothing is ever sent twice.
#
# Central database, like WhatsappMessage, over utf8mb4. `company` is the
# tenant's connection key.
class WhatsappScheduledMessage < ApplicationRecord
  establish_connection(
    ActiveRecord::Base.configurations.configs_for(env_name: Rails.env, name: 'primary')
                      .configuration_hash.merge(encoding: 'utf8mb4', collation: 'utf8mb4_unicode_ci')
  )

  STATUSES = %w[scheduled sending sent replied cancelled failed].freeze
  # The chat dock's limit for a message (WhatsappChatsController::MAX_TEXT).
  MAX_BODY = 4000
  MAX_AHEAD = 90.days
  # Waiting at once. A reminder or two per chat, not a way to send in bulk,
  # which gets a number banned.
  MAX_PER_CHAT = 5
  MAX_PER_COMPANY = 300
  SHOWN_FOR = 3.days

  validates :company, :instance, :jid, :send_at, presence: true
  validates :status, inclusion: { in: STATUSES }
  validate :usable_body
  validate :sendable_time, if: :send_at_changed?
  validate :room_for_another, on: :create

  normalizes :body, with: ->(body) { body.to_s.gsub("\r\n", "\n").strip }
  before_validation { self.chat_name = chat_name.to_s.squish.first(100).presence }

  scope :waiting, -> { where(status: 'scheduled') }
  # This environment's companies only: a copy of the production database
  # restored on a development machine must not send its messages again.
  scope :here, lambda {
    where(company: Rails.env).or(where('company LIKE ?', "#{sanitize_sql_like("#{Rails.env}_")}%"))
  }
  # What a chat (or the inbox) lists: waiting, and not sent for a reason
  # nobody has dismissed yet.
  scope :shown, lambda {
    where(status: %w[scheduled sending])
      .or(where(status: %w[failed replied], dismissed_at: nil, updated_at: SHOWN_FOR.ago..))
      .order(:send_at, :id)
  }
  # One chat's, under any of its addresses or its phone.
  scope :for_chat, lambda { |instance, jids, phone|
    chat = where(instance: instance)
    phone.present? ? chat.where(jid: jids).or(chat.where(phone: phone)) : chat.where(jid: jids)
  }

  # The webhook's side of cancel_on_reply: an incoming message calls off what
  # was waiting for that chat, if it was sent after the message was scheduled
  # (Evolution replays old ones after a reconnect). Never fails the webhook.
  def self.consider(instance, body)
    return unless body['event'].to_s == 'messages.upsert'

    raws = WhatsappAutoLead.incoming(body['data'])
    return if raws.empty?

    waiting = where(instance: instance.to_s).waiting.where(cancel_on_reply: true).to_a
    return if waiting.empty?

    number = WhatsappNumber.find_by(instance: instance) or return
    raws.each do |raw|
      jids = [raw['key']['remoteJid'], raw['key']['remoteJidAlt']].compact_blank
      phone = WhatsappAutoLead.phone_of(number, raw)
      waiting.each do |row|
        next unless jids.include?(row.jid) || (phone && phone == row.phone)

        row.move('scheduled', 'replied') if raw['messageTimestamp'].to_i >= row.created_at.to_i
      end
    end
  rescue StandardError => e
    Rails.logger.warn("[WhatsappScheduled] #{instance}: #{e.class}: #{e.message}")
  end

  # Changes the status only if it is still from; true when it was.
  def move(from, to, **also)
    done = self.class.where(id: id, status: from)
               .update_all({ status: to, updated_at: Time.current }.merge(also)) == 1
    reload if done
    done
  end

  # Whether the customer has written since this was scheduled, by the app's
  # copy of the chat: the job's check, for a message the webhook missed.
  def replied_since?
    chat = WhatsappMessage.where(instance: instance)
    chat = phone.present? ? chat.where(remote_jid: jid).or(chat.where(phone: phone)) : chat.where(remote_jid: jid)
    chat.where(from_me: false).where(sent_at: created_at.change(usec: 0)..).exists?
  end

  def group?
    jid.to_s.end_with?('@g.us')
  end

  private

  def usable_body
    errors.add(:base, 'Type a message first.') if body.blank?
    errors.add(:base, "Messages can be at most #{MAX_BODY} characters.") if body.to_s.length > MAX_BODY
  end

  def sendable_time
    return if send_at.blank?

    errors.add(:base, 'Pick a time in the future.') if send_at <= Time.current
    errors.add(:base, "Pick a time within the next #{MAX_AHEAD.in_days.to_i} days.") if send_at > MAX_AHEAD.from_now
  end

  def room_for_another
    if self.class.where(instance: instance, jid: jid).waiting.count >= MAX_PER_CHAT
      errors.add(:base, "This chat already has #{MAX_PER_CHAT} scheduled messages. Cancel one first.")
    elsif self.class.where(company: company).waiting.count >= MAX_PER_COMPANY
      errors.add(:base, "The company already has #{MAX_PER_COMPANY} scheduled messages waiting.")
    end
  end
end
