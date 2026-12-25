# frozen_string_literal: true

# What was written in the WhatsApp groups of a company's numbers, so the chat
# dock's search finds it (WhatsappMessageSearch): Evolution cannot look for a
# text. For the search only. WhatsappMessage stays one-to-one chats, which the
# lead card, health checks, API feed and welcome message count on.
#
# Filled by WhatsappMessage.store, from whatever that is handed: the webhook,
# threads the dock reads, sends, and the history copy (WhatsappMessage.backfill).
# Only messages with words (a text, a caption, a file's name) are kept.
#
# Central database over utf8mb4, like WhatsappMessage.
class WhatsappGroupMessage < ApplicationRecord
  establish_connection(
    ActiveRecord::Base.configurations.configs_for(env_name: Rails.env, name: 'primary')
                      .configuration_hash.merge(encoding: 'utf8mb4', collation: 'utf8mb4_unicode_ci')
  )

  GROUP_JID = /@g\.us\z/
  MERGE_SQL = <<~SQL.squish
    body = VALUES(body),
    sender_jid = COALESCE(sender_jid, VALUES(sender_jid)),
    push_name = COALESCE(VALUES(push_name), push_name),
    updated_at = VALUES(updated_at)
  SQL

  # Keeps the group messages among raws (Evolution records) and drops those
  # deleted since. Returns how many were kept. Never raises: the search's copy
  # must not cost the caller its own (nor before its migration has run).
  def self.store(number, raws)
    raws = Array.wrap(raws).select { |raw| raw.is_a?(Hash) && raw.dig('key', 'remoteJid').to_s.match?(GROUP_JID) }
    return 0 if raws.empty?

    now = Time.current
    gone = []
    rows = raws.filter_map do |raw|
      message = WhatsappInbox.message(raw)
      next unless message && message[:id].present? && message[:ts].to_i.positive?
      next gone.push(message[:id].to_s) && nil if message[:deleted]

      row_for(number, raw, message, now)
    end
    where(instance: number.instance, message_id: gone).delete_all if gone.any?
    rows = rows.uniq { |r| r[:message_id] }
    upsert_all(rows, on_duplicate: Arel.sql(MERGE_SQL), record_timestamps: false) if rows.any?
    rows.size
  rescue StandardError => e
    Rails.logger.warn("[WhatsappGroupMessage] #{number&.instance} not saved: #{e.class}: #{e.message.first(200)}")
    0
  end

  # As WhatsappMessage.matching_keys; none before the migration has run.
  def self.matching_keys(instances, term, limit:)
    return [] unless table_exists?

    WhatsappContact.with_words(where(instance: instances), :body, term)
                   .optimizer_hints("MAX_EXECUTION_TIME(#{WhatsappMessage::SEARCH_MS})")
                   .order(sent_at: :desc, id: :desc).limit(limit).pluck(:sent_at, :id)
  end

  def self.row_for(number, raw, message, now)
    body = message[:text].to_s
    return if body.blank? || WhatsappMessage::WORDLESS.include?(body) || (message[:media] && body == 'Sticker')

    from_me = message[:from_me]
    {
      company: number.company, instance: number.instance, message_id: message[:id].to_s.first(100),
      remote_jid: raw.dig('key', 'remoteJid').to_s.first(80), sender_jid: (message[:participant].to_s.first(80).presence unless from_me),
      push_name: (raw['pushName'].to_s.first(255).presence unless from_me), from_me: from_me,
      body: body.first(20_000), sent_at: Time.zone.at(message[:ts].to_i), created_at: now, updated_at: now
    }
  end
  private_class_method :row_for

  # A group has no phone, and its ticks are not kept.
  def phone = nil
  def status = nil
end
