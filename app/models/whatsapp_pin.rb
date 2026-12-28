# frozen_string_literal: true

# Something pinned in one of a company's WhatsApp numbers, by anyone, for
# everyone who sees that number: a chat at the top of the dock's list
# (message_id nil), or a message at the top of its chat. It stays until
# someone unpins it.
#
# The CRM's own: Evolution 2.3.7 has no call to pin a chat or a message on the
# phone, so nothing is sent to WhatsApp and the other side sees nothing.
#
# jids: every address of the chat (its LID and its phone, WhatsappInbox.chats
# :jids), any of which finds it.
#
# Central database over utf8mb4 (a message's text has emoji), like
# WhatsappMessage; `company` is the tenant's connection key.
class WhatsappPin < ApplicationRecord
  establish_connection(
    ActiveRecord::Base.configurations.configs_for(env_name: Rails.env, name: 'primary')
                      .configuration_hash.merge(encoding: 'utf8mb4', collation: 'utf8mb4_unicode_ci')
  )

  # The whole company shares them, so more than WhatsApp's three a person.
  MAX_CHATS = 20
  # As on WhatsApp.
  MAX_MESSAGES = 3

  # Pinning past MAX_CHATS or MAX_MESSAGES.
  class Full < StandardError; end

  serialize :jids, coder: JSON

  scope :chats, -> { where(message_id: nil) }
  scope :messages, -> { where.not(message_id: nil) }

  class << self
    # The instance's pinned chats, newest pin first; none before the
    # migration has run.
    def chats_of(instance)
      return [] unless table_exists?

      chats.where(instance: instance).order(pinned_at: :desc, id: :desc).to_a
    end

    # When the chat with these addresses was pinned (unix time), or nil.
    def pinned_at(pins, jids)
      pins.find { |pin| pin.for_chat?(jids) }&.pinned_at&.to_i
    end

    # Pins (or with pinned: false unpins) the chat with these addresses.
    # Returns when it was pinned, or nil. Raises Full past MAX_CHATS.
    def set_chat!(number, jids, pinned:, by: nil)
      jids = clean(jids)
      return if jids.empty?

      pins = chats_of(number.instance)
      mine = pins.select { |pin| pin.for_chat?(jids) }
      unless pinned
        mine.each(&:destroy!)
        return
      end
      if (kept = mine.first)
        # Already pinned: keeps its place, with every address it has now.
        kept.update!(jids: kept.jids | jids)
        return kept.pinned_at.to_i
      end
      raise Full if pins.size >= MAX_CHATS

      create!(company: number.company, instance: number.instance, jids: jids, pinned_at: Time.current, **pinner(by)).pinned_at.to_i
    end

    # The chat's pinned messages, newest pin first, as the dock shows them.
    def messages_of(instance, jids)
      return [] unless table_exists?

      in_chat(instance, jids).map(&:as_message)
    end

    # Pins a message ({ body:, author:, from_me:, sent_at: }). Pinning one
    # again changes nothing. Raises Full past MAX_MESSAGES.
    def add_message!(number, jids, message_id, by: nil, **message)
      jids = clean(jids)
      pins = in_chat(number.instance, jids)
      return if pins.any? { |pin| pin.message_id == message_id }
      raise Full if pins.size >= MAX_MESSAGES

      create!(company: number.company, instance: number.instance, jids: jids, message_id: message_id, pinned_at: Time.current,
              body: message[:body].to_s.squish.truncate(300).presence || 'Message',
              author: message[:author].to_s.squish.first(100).presence,
              from_me: message[:from_me] ? true : false, sent_at: message[:sent_at], **pinner(by))
    end

    # True when it was pinned.
    def remove_message!(instance, message_id)
      return false unless table_exists?

      messages.where(instance: instance, message_id: message_id).delete_all.positive?
    end

    private

    def in_chat(instance, jids)
      messages.where(instance: instance).order(pinned_at: :desc, id: :desc).select { |pin| pin.for_chat?(jids) }
    end

    def clean(jids)
      Array(jids).map(&:to_s).compact_blank.uniq
    end

    def pinner(user)
      { pinned_by_id: user&.id, pinned_by_name: (user&.name.presence || user&.email.to_s.split('@').first)&.first(100) }
    end
  end

  def for_chat?(addresses)
    Array(jids).intersect?(Array(addresses).map(&:to_s))
  end

  def as_message
    { id: message_id, text: body, author: author, from_me: from_me, ts: sent_at.to_i, by: pinned_by_name }
  end
end
