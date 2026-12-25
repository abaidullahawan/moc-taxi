# frozen_string_literal: true

# The app's own copy of a WhatsApp message to or from one of a company's
# numbers (WhatsappNumber), so chat history does not depend on the gateway's
# store. The lead page's WhatsApp card reads it
# (WhatsappChatsController#lead_history).
#
# Rows come in from five places, all through .store / .mark_status, and the
# same message arriving twice merges into one row (unique instance +
# message_id):
#   * the webhook, as messages and ticks happen (WhatsappEventsEndpoint);
#   * sends from the chat dock, with the user who sent them (sent_by_user_id);
#   * "Send PDF on WhatsApp" (WhatsappDocumentJob), with its user too;
#   * the lead card topping itself up from the gateway when it opens;
#   * `bin/rails whatsapp:backfill_messages`, for history from before.
#
# Merging never loses what is known: a sender, phone, thumbnail or file name
# once set stays, and a tick only moves forward (sent → delivered → read).
#
# Only one-to-one chats (phone and private LID addresses); status broadcasts
# are not kept, and groups only for the search, in WhatsappGroupMessage. `phone` is the other party's international digits,
# nil for a LID whose phone is not known yet.
#
# Central database, like WhatsappNumber: the webhook may not switch tenant
# databases. `company` is the tenant's connection key.
class WhatsappMessage < ApplicationRecord
  # The central database, but over utf8mb4: database.yml connects as 3-byte
  # utf8, which rejects every emoji -- and media rows start with one ("📷 Photo",
  # "📄 file.pdf") -- with "Incorrect string value". Its own pool, so nothing
  # else's encoding changes.
  establish_connection(
    ActiveRecord::Base.configurations.configs_for(env_name: Rails.env, name: 'primary')
                      .configuration_hash.merge(encoding: 'utf8mb4', collation: 'utf8mb4_unicode_ci')
  )

  STATUSES = %w[pending sent delivered read].freeze
  KEPT_JID = /@(s\.whatsapp\.net|lid)\z/
  MAX_THUMB = 120_000 # characters of data: URI; WhatsappInbox caps the bytes at 60 KB

  FIELD = "'#{STATUSES.join("','")}'"
  MERGE_SQL = <<~SQL.squish
    phone = COALESCE(phone, VALUES(phone)),
    whatsapp_number_id = COALESCE(whatsapp_number_id, VALUES(whatsapp_number_id)),
    sent_by_user_id = COALESCE(sent_by_user_id, VALUES(sent_by_user_id)),
    push_name = COALESCE(VALUES(push_name), push_name),
    body = IF(COALESCE(VALUES(body), '') <> '', VALUES(body), body),
    file_name = COALESCE(file_name, VALUES(file_name)),
    thumb = COALESCE(thumb, VALUES(thumb)),
    media_ref = COALESCE(media_ref, VALUES(media_ref)),
    status = IF(FIELD(VALUES(status), #{FIELD}) > FIELD(status, #{FIELD}), VALUES(status), status),
    updated_at = VALUES(updated_at)
  SQL

  # Saves Evolution message records -- findMessages rows, webhook data, or a
  # send's answer -- for number (a WhatsappNumber). phone: the other party,
  # when the caller knows it (a chat read by phone). sent_by: the user id
  # that sent them from the app. Returns how many were kept.
  def self.store(number, raws, phone: nil, sent_by: nil)
    return 0 unless number

    now = Time.current
    groups = WhatsappGroupMessage.store(number, raws)
    rows = Array.wrap(raws).filter_map { |raw| row_for(number, raw, phone, sent_by, now) }.uniq { |r| r[:message_id] }
    return groups if rows.empty?

    upsert_all(rows, on_duplicate: Arel.sql(MERGE_SQL), record_timestamps: false)
    rows.size + groups
  end

  # A tick from the webhook (messages.update); never moves backwards.
  def self.mark_status(instance, message_id, status)
    return unless STATUSES.include?(status) && message_id.present?

    where(instance: instance, message_id: message_id)
      .where("FIELD(status, #{FIELD}) < FIELD(?, #{FIELD})", status)
      .update_all(status: status, updated_at: Time.current)
  end

  # One Evolution webhook body (WhatsappEventsEndpoint): messages are saved,
  # ticks applied. Unknown instances (another app's) are ignored.
  def self.capture(instance, body)
    event = body['event'].to_s
    return unless %w[messages.upsert send.message messages.update].include?(event)

    number = WhatsappNumber.find_by(instance: instance)
    return unless number

    data = body['data']
    if event == 'messages.update'
      Array.wrap(data).each do |u|
        next unless u.is_a?(Hash)

        mark_status(instance, u['keyId'].presence || u.dig('key', 'id'), WhatsappInbox::STATUS[u['status'].to_s])
      end
    else
      store(number, data.is_a?(Hash) && data.key?('messages') ? data['messages'] : data)
    end
  end

  # What a photo, a voice note, a deleted message… reads as when it has no
  # words of its own (WhatsappInbox.text_of): nobody wrote those, so a search
  # for "photo" does not list every photo.
  WORDLESS = ['📷 Photo', '🎥 Video', '🎤 Voice message', '🎵 Audio', '📄 Document', '📍 Live location', '📍 Location',
              '👤 Contact', '👤 Contacts', '✏️ Message edited', '🚫 Message deleted'].freeze
  # A LIKE reads every message of the instance (about 2 ms per 1,000): one that
  # runs longer than this is stopped (ActiveRecord::StatementTimeout), so a
  # search cannot hold a web worker.
  SEARCH_MS = 3000

  # The instances' newest limit messages with every word of term in their
  # text, as [sent_at, id] (WhatsappMessageSearch): sorting whole rows took
  # seconds.
  def self.matching_keys(instances, term, limit:)
    WhatsappContact.with_words(where(instance: instances), :body, term)
                   .where.not(body: WORDLESS).where.not(media: true, body: 'Sticker')
                   .where("kind IS NULL OR kind <> 'call'")
                   .optimizer_hints("MAX_EXECUTION_TIME(#{SEARCH_MS})")
                   .order(sent_at: :desc, id: :desc).limit(limit).pluck(:sent_at, :id)
  end

  # One chat's messages back to since (a Time), newest page first, at most
  # pages of per. Shared by the lead card and the backfill.
  def self.fetch_history(gateway, jid, since, pages:, per: 100)
    found = []
    (1..pages).each do |page|
      batch = gateway.messages(jid, page: page, per: per)
      found.concat(batch)
      break if batch.size < per || batch.map { |m| m['messageTimestamp'].to_i }.min < since.to_i
    end
    found
  end

  # Copies every chat of a QR-linked number, groups included (the Evolution
  # gateway's store) back to since into this table. Reads the gateway's
  # database, never the phone, so nothing is sent to WhatsApp. Saving again
  # only re-merges rows already here. Returns [chats read, messages saved];
  # a chat that fails is skipped and reported to on_error.
  # Used by "Sync chat history" (WhatsappHistoryBackfillJob) and
  # `bin/rails whatsapp:backfill_messages`.
  def self.backfill(number, since:, chat_limit: 1000, on_error: nil)
    gateway = number.gateway
    chats = gateway.chats(limit: chat_limit).select { |c| c['remoteJid'].to_s.match?(/@(s\.whatsapp\.net|lid|g\.us)\z/) }
    saved = 0
    chats.each do |chat|
      updated = begin
        Time.zone.parse(chat['updatedAt'].to_s)
      rescue ArgumentError
        nil
      end
      next if updated && updated < since

      raw = fetch_history(gateway, chat['remoteJid'], since, pages: 30, per: 100)
      saved += store(number, raw.select { |m| m['messageTimestamp'].to_i >= since.to_i })
    rescue EvolutionApi::Error => e
      on_error&.call(chat['remoteJid'], e)
    end
    [chats.size, saved]
  end

  def self.row_for(number, raw, phone, sent_by, now)
    return unless raw.is_a?(Hash) && raw['key'].is_a?(Hash)

    key = raw['key']
    jid = key['remoteJid'].to_s
    alt = key['remoteJidAlt'].to_s
    return unless jid.match?(KEPT_JID) && jid != WhatsappInbox::OFFICIAL_JID && key['id'].present?

    message = WhatsappInbox.message(raw)
    return unless message && message[:ts].to_i.positive?

    from_me = key['fromMe'] == true
    thumb = message[:thumb]
    {
      company: number.company, whatsapp_number_id: number.id, instance: number.instance,
      message_id: key['id'].to_s.first(100), remote_jid: jid.first(80),
      phone: WhatsappInbox.phone_of(jid) || WhatsappInbox.phone_of(alt) || lid_phone(number, jid) || phone.presence,
      from_me: from_me, push_name: (raw['pushName'].to_s.first(255).presence unless from_me),
      kind: message[:kind]&.to_s&.first(20), media: message[:media] == true,
      body: message[:text].to_s.first(20_000), file_name: message[:file_name]&.first(255),
      thumb: (thumb if thumb && thumb.length <= MAX_THUMB),
      # A cloud message's media id (WhatsappCloudApi#media downloads by it).
      media_ref: raw['mediaRef'].to_s.first(64).presence,
      status: message[:status], sent_by_user_id: (sent_by if from_me),
      sent_at: Time.zone.at(message[:ts].to_i), created_at: now, updated_at: now
    }
  end

  # A private LID's phone, when the chat dock has learnt it
  # (WhatsappChatsController#lid_cache_key).
  def self.lid_phone(number, jid)
    return unless jid.end_with?('@lid')

    WhatsappCache.store.read("whatsapp-lid/#{number.instance}/#{jid}").presence
  end

  private_class_method :row_for, :lid_phone

  # The fields the lead card shows, in the chat dock's message shape.
  def as_message
    {
      id: message_id, from_me: from_me, text: body.to_s, media: media, kind: kind, file_name: file_name,
      thumb: thumb, ts: sent_at.to_i, at: sent_at.iso8601, status: status, author: (push_name unless from_me)
    }
  end
end
