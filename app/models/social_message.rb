# frozen_string_literal: true

# One message in a SocialConversation. mid is Meta's message id; the same
# message arriving twice (the webhook, its echo of a send from this app, a
# history sync) merges into one row, keeping what is known: the user who sent
# it from the app (sent_by_user_id), and a tick only moves forward
# (sent → delivered → read).
#
# attachments: JSON [{ type: 'image' | 'video' | 'audio' | 'file' | ..., url:, name: }].
# The URLs are Meta's CDN links, which expire after some days.
class SocialMessage < SocialRecord
  STATUSES = %w[sent delivered read].freeze
  FIELD = "'#{STATUSES.join("','")}'"
  MERGE_SQL = <<~SQL.squish
    sent_by_user_id = COALESCE(sent_by_user_id, VALUES(sent_by_user_id)),
    body = IF(COALESCE(VALUES(body), '') <> '', VALUES(body), body),
    attachments = COALESCE(VALUES(attachments), attachments),
    status = IF(status IS NULL OR FIELD(VALUES(status), #{FIELD}) > FIELD(status, #{FIELD}), COALESCE(VALUES(status), status), status),
    updated_at = VALUES(updated_at)
  SQL

  belongs_to :conversation, class_name: 'SocialConversation', foreign_key: :social_conversation_id

  # Saves rows (hashes of this table's columns, without timestamps). Returns
  # the mids that were new.
  def self.store(rows)
    rows = Array.wrap(rows).select { |r| r[:mid].present? }.uniq { |r| r[:mid] }
    return [] if rows.empty?

    known = where(mid: rows.map { |r| r[:mid] }).pluck(:mid)
    now = Time.current
    upsert_all(rows.map { |r| r.merge(created_at: now, updated_at: now) },
               on_duplicate: Arel.sql(MERGE_SQL), record_timestamps: false)
    rows.map { |r| r[:mid] } - known
  end

  # Our messages in conversation up to watermark (a Time) become status.
  def self.mark(conversation_id, status, upto: nil, mids: nil)
    return 0 unless STATUSES.include?(status)

    scope = where(social_conversation_id: conversation_id, from_me: true)
    scope = scope.where(sent_at: ..upto) if upto
    scope = scope.where(mid: mids) if mids
    scope.where("status IS NULL OR FIELD(status, #{FIELD}) < FIELD(?, #{FIELD})", status)
         .update_all(status: status, updated_at: Time.current)
  end

  def attachment_list
    list = attachments.present? ? JSON.parse(attachments) : []
    list.is_a?(Array) ? list : []
  rescue JSON::ParserError
    []
  end

  def as_message(users = {})
    {
      id: mid, from_me: from_me, text: body.to_s, attachments: attachment_list,
      status: status, sent_by: users[sent_by_user_id], at: sent_at.iso8601, ts: sent_at.to_i
    }
  end
end
