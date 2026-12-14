# frozen_string_literal: true

# Turns Evolution API chat and message records (EvolutionApi#chats /
# #messages) into the small JSON the WhatsApp chat dock renders
# (WhatsappChatsController, shared/_whatsapp_chat_dock).
#
# Evolution hands back WhatsApp's own message protos, e.g.
#   { "conversation" => "hi" } or { "imageMessage" => { "caption" => ... } },
# so each kind is reduced here to one line of text. The dock shows text only;
# media is named ("Photo", the document's file name) rather than downloaded.
module WhatsappInbox
  # Status updates and channels are not conversations.
  HIDDEN_JID = /@(broadcast|newsletter)\z/
  # A chat's jid as the dock passes it back: a phone, group or LID address.
  JID = /\A[0-9A-Za-z.:_-]{3,64}@(s\.whatsapp\.net|g\.us|lid)\z/

  # Protocol traffic (deletes, edits, key exchange) that is not a message.
  SKIPPED_TYPES = %w[protocolMessage senderKeyDistributionMessage messageContextInfo reactionMessage].freeze

  STATUS = {
    'PENDING' => 'pending', 'SERVER_ACK' => 'sent', 'DELIVERY_ACK' => 'delivered',
    'READ' => 'read', 'PLAYED' => 'read'
  }.freeze

  # WhatsApp's own account (security codes, "Interactive" notices).
  OFFICIAL_JID = '0@s.whatsapp.net'
  # Evolution's placeholder for "me" in pushName (it is Brazilian).
  SELF_NAMES = %w[Você You].freeze

  module_function

  # contacts:   EvolutionApi#contacts, for names the chats themselves lack.
  # lid_phones: EvolutionApi#lid_phones for the chats' private LIDs.
  # crm_names:  .crm_names for the chats' phones; the name the company saved
  #             for that number on a lead or party wins over WhatsApp's.
  #
  # One person can come back as two chats: the history synced at linking is
  # often filed under their LID ("1800…@lid"), and later messages under their
  # phone ("92300…@s.whatsapp.net"). Chats whose phone is known (from the
  # last message's key.remoteJidAlt, or lid_phones) are merged into that
  # phone's chat; :jids lists every address the merged chat's messages live under.
  def chats(raw_chats, contacts = [], lid_phones: {}, crm_names: {})
    names = contact_names(contacts)
    merged = {}
    raw_chats.each do |raw|
      chat = chat(raw, names, lid_phones, crm_names)
      next unless chat

      if (prev = merged[chat[:jid]])
        newer, older = prev[:at].to_s >= chat[:at].to_s ? [prev, chat] : [chat, prev]
        newer[:jids] |= older[:jids]
        newer[:unread] += older[:unread]
        newer[:picture] ||= older[:picture]
        newer[:name] = older[:name] if newer[:unknown] && !older[:unknown]
        newer[:unknown] &&= older[:unknown]
        newer[:crm] ||= older[:crm]
        merged[chat[:jid]] = newer
      else
        merged[chat[:jid]] = chat
      end
    end
    merged.values.sort_by { |c| c[:at].to_s }.reverse
  end

  def chat(raw, names = {}, lid_phones = {}, crm_names = {})
    raw_jid = raw['remoteJid'].to_s
    return if raw_jid.blank? || raw_jid.match?(HIDDEN_JID)

    last = raw['lastMessage'].is_a?(Hash) ? raw['lastMessage'] : {}
    key = last['key'].is_a?(Hash) ? last['key'] : {}
    phone = phone_for(raw, lid_phones)
    jid = phone ? "#{phone}@s.whatsapp.net" : raw_jid

    name = [(crm_names[phone.last(10)] if phone), names[jid], names[raw_jid], raw['pushName'],
            (last['pushName'] unless key['fromMe'] == true)]
           .find { |n| real_name?(n, raw_jid) }
    unknown = name.nil?
    name ||= if raw_jid == OFFICIAL_JID then 'WhatsApp'
             elsif phone then "+#{phone}"
             else 'Unknown contact'
             end
    {
      jid: jid,
      jids: [jid, raw_jid].uniq,
      name: name,
      unknown: unknown,
      phone: phone,
      # A lead, customer or supplier has this number (crm_names).
      crm: phone.present? && crm_names.key?(phone.last(10)),
      group: raw_jid.end_with?('@g.us'),
      picture: raw['profilePicUrl'].presence || names["pic:#{jid}"] || names["pic:#{raw_jid}"],
      preview: last.present? ? text_of(last['message'], last['messageType']) : nil,
      from_me: key['fromMe'] == true,
      at: timestamp(last['messageTimestamp']) || raw['updatedAt'],
      unread: raw['unreadCount'].to_i
    }
  end

  # A chat's phone (international digits): from its own jid, its last
  # message's remoteJidAlt, or lid_phones for a private LID.
  def phone_for(raw, lid_phones = {})
    jid = raw['remoteJid'].to_s
    phone_of(jid) || phone_of(raw.dig('lastMessage', 'key', 'remoteJidAlt')) || lid_phones[jid]
  end

  # { "1800…@lid" => "923001234567" } worked out from Evolution's contacts,
  # for LIDs whose phone Evolution itself does not know. WhatsApp keeps one
  # person as two contacts (their LID and their phone), and Evolution 2.3.7
  # drops the link between them. Two things still tie them together:
  #
  #   * the same profile photo (WhatsApp serves one file per person), and
  #   * the same name, when exactly one phone contact carries it.
  #
  # Only an unambiguous match counts; on a real linked number the two agreed
  # every time both applied (2026-10-20).
  def contact_lid_phones(contacts)
    lids, phones = Array(contacts).partition { |c| c['remoteJid'].to_s.end_with?('@lid') }
    phones = phones.filter_map { |c| [phone_of(c['remoteJid']), c] if phone_of(c['remoteJid']) }

    by_pic = unique_index(phones) { |c| pic_path(c['profilePicUrl']) }
    by_name = unique_index(phones) { |c| match_name(c['pushName'], c['remoteJid']) }
    lids.each_with_object({}) do |c, found|
      phone = by_pic[pic_path(c['profilePicUrl'])] || by_name[match_name(c['pushName'], c['remoteJid'])]
      found[c['remoteJid']] = phone if phone
    end
  end

  # { key => phone } for the keys exactly one phone contact has.
  def unique_index(phones)
    phones.group_by { |_, c| yield(c) }.each_with_object({}) do |(key, list), index|
      index[key] = list.first.first if key && list.map(&:first).uniq.one?
    end
  end

  # A profile photo's file, without the signed query string that changes.
  def pic_path(url)
    url.to_s.split('?').first.presence
  end

  def match_name(name, jid)
    name.to_s.strip.downcase.squeeze(' ').presence if real_name?(name, jid)
  end

  # The private LIDs among raw_chats whose phone is not in the chat itself.
  def unresolved_lids(raw_chats)
    raw_chats.filter_map do |raw|
      jid = raw['remoteJid'].to_s
      jid if jid.end_with?('@lid') && phone_for(raw).nil?
    end.uniq
  end

  # { last 10 digits => name } for the phones that match a contact in this
  # company's CRM (a lead, customer or supplier), so a chat shows the name the
  # company saved rather than WhatsApp's. Mobiles are stored in every format
  # ("0300-1234567", "+92 300…"), so they are compared on their last 10 digits.
  #
  # CRM_MOBILE_SQL is served by the functional index index_contacts_on_mobile_tail
  # (db/migrate/20261119090000_add_crm_load_indexes.rb) only while the two read
  # exactly alike, so change neither alone. The _utf8mb4 introducers are what
  # let MySQL match them: with bare literals the app's utf8 connection and the
  # index's definition differ, and every match read the whole contacts table.
  CRM_DIGITS_SQL = "REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(contacts.mobile, _utf8mb4'-', _utf8mb4''), " \
                   "_utf8mb4' ', _utf8mb4''), _utf8mb4'+', _utf8mb4''), _utf8mb4'(', _utf8mb4''), " \
                   "_utf8mb4')', _utf8mb4'')"
  CRM_MOBILE_SQL = "RIGHT(#{CRM_DIGITS_SQL}, 10)"
  # Leads first: on the leads page a number's lead is the name people know.
  CRM_TYPES = %w[Lead SysUser].freeze

  def crm_names(phones)
    tails = Array(phones).compact.map { |p| p.to_s.last(10) }.select { |t| t.length == 10 }.uniq
    return {} if tails.empty?

    rows = Contact.where(contactable_type: CRM_TYPES).where("#{CRM_MOBILE_SQL} IN (?)", tails)
                  .pluck(Arel.sql(CRM_MOBILE_SQL), :contactable_type, :contactable_id)
    CRM_TYPES.each_with_object({}) do |type, found|
      list = rows.select { |r| r[1] == type }
      next if list.empty?

      named = type.constantize.where(id: list.map(&:last)).pluck(:id, :name).to_h
      list.each { |tail, _, id| found[tail] ||= named[id].to_s.strip.presence }
    end.compact
  rescue ActiveRecord::ActiveRecordError => e
    Rails.logger.warn("WhatsappInbox.crm_names: #{e.message}")
    {}
  end

  # { jid => name, "pic:jid" => url } from Evolution's contacts.
  def contact_names(contacts)
    Array(contacts).each_with_object({}) do |c, map|
      jid = c['remoteJid'].to_s
      next if jid.blank?

      map[jid] = c['pushName'] if real_name?(c['pushName'], jid)
      map["pic:#{jid}"] = c['profilePicUrl'] if c['profilePicUrl'].present?
    end
  end

  # Evolution fills a missing name with the address's digits ("1800580…"),
  # and "me" with "Você"; neither names anybody.
  def real_name?(name, jid)
    name = name.to_s.strip
    return false if name.blank? || SELF_NAMES.include?(name)
    return false if name.match?(/\A[+\d\s()-]+\z/)

    name != jid.to_s.split('@').first
  end

  # Oldest first, as a chat reads. raw_messages may come from several of one
  # chat's addresses (see .chats), so the same message can appear twice.
  def messages(raw_messages)
    raw_messages.uniq { |raw| raw.dig('key', 'id') || raw.object_id }
                .filter_map { |raw| message(raw) }.sort_by { |m| m[:ts] }
  end

  # A cloud number's records (WhatsappCloudApi, WhatsappCloudEvents) carry
  # the finished message under 'stored' instead of a WhatsApp proto: Meta's
  # payloads are already plain, and history comes back from WhatsappMessage.
  def message(raw)
    return raw['stored'].symbolize_keys if raw['stored'].is_a?(Hash)
    return if SKIPPED_TYPES.include?(raw['messageType'].to_s)

    body = raw['message']
    return unless body.is_a?(Hash)

    kinds = body.keys - SKIPPED_TYPES
    return if kinds.empty?

    key = raw['key'].is_a?(Hash) ? raw['key'] : {}
    ts = raw['messageTimestamp'].to_i
    updates = Array(raw['MessageUpdate']).filter_map { |u| u['status'] if u.is_a?(Hash) }
    {
      id: key['id'],
      from_me: key['fromMe'] == true,
      author: (raw['pushName'] if key['remoteJid'].to_s.end_with?('@g.us') && key['fromMe'] != true),
      text: text_of(body, raw['messageType']),
      media: media?(body),
      kind: media_kind(body),
      file_name: unwrap(body).dig('documentMessage', 'fileName').presence,
      thumb: thumbnail(body),
      ts: ts,
      at: timestamp(ts),
      status: STATUS[updates.last || raw['status']]
    }
  end

  # The one line a message shows as, in the thread and as a chat's preview.
  def text_of(body, type = nil)
    return '' unless body.is_a?(Hash)

    body = unwrap(body)

    # Business messages (auto-replies, offers, menus) keep their text deeper in.
    business = business_text(body)
    return business if business.present?

    if body['conversation'].present? then body['conversation']
    elsif (t = body.dig('extendedTextMessage', 'text')).present? then t
    elsif (m = body['imageMessage']) then ['📷', m['caption'].presence || 'Photo'].join(' ')
    elsif (m = body['videoMessage']) then ['🎥', m['caption'].presence || 'Video'].join(' ')
    elsif (m = body['audioMessage']) then m['ptt'] ? '🎤 Voice message' : '🎵 Audio'
    elsif (m = body['documentMessage']) then ['📄', m['fileName'].presence || 'Document', m['caption'].presence].compact.join(' ')
    elsif body['stickerMessage'] then 'Sticker'
    elsif body['locationMessage'] || body['liveLocationMessage'] then '📍 Location'
    elsif (m = body['contactMessage']) then "👤 #{m['displayName'].presence || 'Contact'}"
    elsif body['contactsArrayMessage'] then '👤 Contacts'
    elsif (m = body['pollCreationMessage'] || body['pollCreationMessageV3']) then "📊 #{m['name']}"
    elsif (m = body['reactionMessage']) then "Reacted #{m['text']}"
    elsif (m = body['buttonsResponseMessage']) then m['selectedDisplayText'].to_s
    elsif (m = body['listResponseMessage']) then m['title'].to_s
    else type.to_s.delete_suffix('Message').presence&.humanize || 'Message'
    end
  end

  # The visible text of a template / buttons / interactive / list message,
  # title and body on separate lines; nil for any other kind.
  def business_text(body)
    tpl = body['templateMessage']
    if tpl.is_a?(Hash)
      t = tpl['hydratedTemplate'] || tpl['hydratedFourRowTemplate'] || tpl['fourRowTemplate'] || {}
      return [t['hydratedTitleText'], t['hydratedContentText'], t['hydratedFooterText']]
             .map { |s| s.to_s.strip.presence }.compact.join("\n").presence
    end
    if (m = body['buttonsMessage'] || body['buttonsMessageV2']).is_a?(Hash)
      return [m['text'], m['contentText'], m['footerText']].map { |s| s.to_s.strip.presence }.compact.join("\n").presence
    end
    if (m = body['interactiveMessage']).is_a?(Hash)
      return [m.dig('header', 'title'), m.dig('body', 'text'), m.dig('footer', 'text')]
             .map { |s| s.to_s.strip.presence }.compact.join("\n").presence
    end
    if (m = body['listMessage']).is_a?(Hash)
      return [m['title'], m['description'], m['footerText']].map { |s| s.to_s.strip.presence }.compact.join("\n").presence
    end
    (m = body['templateButtonReplyMessage']).is_a?(Hash) ? m['selectedDisplayText'].presence : nil
  end

  # A photo's or video's small preview as a data: URL, from the jpegThumbnail
  # WhatsApp sends with it. Evolution stores those bytes either as base64 or
  # as a { "0" => 255, "1" => 216, … } object; anything over 60 KB is dropped
  # so a chat's JSON stays small.
  def thumbnail(body)
    media = body['imageMessage'] || body['videoMessage'] || body.dig('viewOnceMessage', 'message', 'imageMessage')
    raw = media.is_a?(Hash) ? media['jpegThumbnail'] : nil
    bytes = case raw
            when String then (Base64.strict_decode64(raw) rescue nil)
            when Hash then raw.sort_by { |k, _| k.to_i }.map(&:last).pack('C*') if raw.keys.all? { |k| k.to_s.match?(/\A\d+\z/) }
            when Array then raw.pack('C*')
            end
    return if bytes.blank? || bytes.bytesize > 60.kilobytes

    "data:image/jpeg;base64,#{Base64.strict_encode64(bytes)}"
  rescue ArgumentError, TypeError, RangeError
    nil
  end

  # The message inside WhatsApp's wrappers (disappearing, view-once,
  # document-with-caption), which carry no content of their own.
  WRAPPERS = %w[ephemeralMessage viewOnceMessage viewOnceMessageV2 documentWithCaptionMessage].freeze

  def unwrap(body)
    3.times do
      wrapper = WRAPPERS.find { |w| body.dig(w, 'message').is_a?(Hash) }
      break unless wrapper

      body = body[wrapper]['message']
    end
    body
  end

  # What WhatsappChatsController#file can fetch for this message: 'image',
  # 'video', 'audio', 'document' or 'sticker'; nil for text.
  MEDIA_KINDS = {
    'imageMessage' => 'image', 'videoMessage' => 'video', 'audioMessage' => 'audio',
    'documentMessage' => 'document', 'stickerMessage' => 'sticker'
  }.freeze

  def media_kind(body)
    inner = unwrap(body)
    MEDIA_KINDS.find { |type, _| inner[type].is_a?(Hash) }&.last
  end

  def media?(body)
    (body.keys & %w[imageMessage videoMessage audioMessage documentMessage documentWithCaptionMessage stickerMessage]).any?
  end

  # "923001234567@s.whatsapp.net" -> "923001234567"; nil for groups and LIDs,
  # whose address is not a phone number.
  def phone_of(jid)
    jid.to_s[/\A(\d{6,15})(:\d+)?@s\.whatsapp\.net\z/, 1]
  end

  def timestamp(value)
    seconds = value.to_i
    Time.zone.at(seconds).iso8601 if seconds.positive?
  end
end
