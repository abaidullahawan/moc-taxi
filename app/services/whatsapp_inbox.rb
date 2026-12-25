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
  # secretEncryptedMessage / editedMessage are edits of an earlier message
  # (see .edits); shown as bubbles they read "Secretencrypted" / "Edited".
  # albumMessage: an album's header (its photo and video counts); each item
  # comes as its own associatedChildMessage (WRAPPERS).
  SKIPPED_TYPES = %w[protocolMessage senderKeyDistributionMessage messageContextInfo reactionMessage
                     secretEncryptedMessage editedMessage albumMessage].freeze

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
  #             for that number on a lead or party wins over WhatsApp's, and
  #             a contact saved from the dock ("contact:<tail>" keys,
  #             WhatsappContact) over that.
  #
  # One person can come back as two chats: the history synced at linking is
  # often filed under their LID ("1800…@lid"), and later messages under their
  # phone ("92300…@s.whatsapp.net"). Chats whose phone is known (from the
  # last message's key.remoteJidAlt, or lid_phones) are merged into that
  # phone's chat; :jids lists every address the merged chat's messages live under.
  # people: WhatsappMentions.labels, for the previews' @mentions.
  # group_names: { group jid => subject } as WhatsApp names the groups now
  # (WhatsappGroupNames, see .group_jids); wins over Evolution's own name.
  # saved_names: { jid => name } saved in the phone's address book
  # (WhatsappPhonebook.names); the CRM's name wins over it.
  def chats(raw_chats, contacts = [], lid_phones: {}, crm_names: {}, people: {}, group_names: {}, saved_names: {})
    names = contact_names(contacts).merge(group_names.transform_keys { |jid| "group:#{jid}" })
                                   .merge(saved_names.transform_keys { |jid| "saved:#{jid}" })
    merged = {}
    raw_chats.each do |raw|
      chat = chat(raw, names, lid_phones, crm_names, people)
      next unless chat

      if (prev = merged[chat[:jid]])
        newer, older = prev[:at].to_s >= chat[:at].to_s ? [prev, chat] : [chat, prev]
        newer[:jids] |= older[:jids]
        newer[:unread] += older[:unread]
        newer[:picture] ||= older[:picture]
        newer[:name] = older[:name] if newer[:unknown] && !older[:unknown]
        newer[:push_name] ||= older[:push_name]
        newer[:unknown] &&= older[:unknown]
        newer[:crm] ||= older[:crm]
        newer[:contact] ||= older[:contact]
        merged[chat[:jid]] = newer
      else
        merged[chat[:jid]] = chat
      end
    end
    merged.values.sort_by { |c| c[:at].to_s }.reverse
  end

  # A group is named by its subject only: as WhatsApp gives it now
  # (WhatsappGroupNames), else as Evolution's chat list gives it as pushName
  # (its Chat record's name, which Evolution never updates on a rename). The
  # group's Contact record and its last message carry the pushName of
  # whoever wrote last, so going by those renamed the group after each new
  # message.
  #
  # A person is named as WhatsApp itself lists them: by the name the company
  # saved for the number (the CRM, .crm_names, else the linked phone's
  # address book, WhatsappPhonebook), and otherwise by the number, with the
  # name they gave themselves on WhatsApp beside it as push_name ("~Bilal").
  # Evolution's own contacts only have that last one: every incoming message
  # overwrites the saved name there. A chat with no phone (a LID WhatsApp
  # will not resolve) keeps the WhatsApp name as its title: there is no
  # number to show.
  def chat(raw, names = {}, lid_phones = {}, crm_names = {}, people = {})
    raw_jid = raw['remoteJid'].to_s
    return if raw_jid.blank? || raw_jid.match?(HIDDEN_JID)

    last = raw['lastMessage'].is_a?(Hash) ? raw['lastMessage'] : {}
    key = last['key'].is_a?(Hash) ? last['key'] : {}
    phone = phone_for(raw, lid_phones)
    jid = phone ? "#{phone}@s.whatsapp.net" : raw_jid

    group = raw_jid.end_with?('@g.us')
    push_name = unless group
                  [names[jid], names[raw_jid], raw['pushName'], (last['pushName'] unless key['fromMe'] == true)]
                    .find { |n| real_name?(n, raw_jid) }&.strip
                end
    # A contact saved from the dock ("contact:<tail>", WhatsappContact) first,
    # then a lead's or party's name.
    contact_name = crm_names["contact:#{phone.last(10)}"] if phone && !group
    crm_name = contact_name.presence || (crm_names[phone.last(10)] if phone && !group)
    name = if group
             [names["group:#{raw_jid}"], raw['pushName']].find { |n| real_name?(n, raw_jid) }
           else
             crm_name.presence || names["saved:#{jid}"] || names["saved:#{raw_jid}"] || (push_name unless phone)
           end
    unknown = name.nil? && push_name.nil?
    name ||= if raw_jid == OFFICIAL_JID then 'WhatsApp'
             elsif phone then "+#{phone}"
             elsif group then 'Group'
             else 'Unknown contact'
             end
    {
      jid: jid,
      jids: [jid, raw_jid].uniq,
      name: name,
      # The name they gave themselves on WhatsApp, shown as "~name" beside a
      # number; nil for groups and once it is the title anyway.
      push_name: (push_name unless push_name == name),
      unknown: unknown,
      phone: phone,
      # A lead, customer or supplier has this number (crm_names).
      crm: phone.present? && crm_names.key?(phone.last(10)),
      # Saved as a contact from the dock (WhatsappContact): its name is the title.
      contact: contact_name.present?,
      group: group,
      picture: raw['profilePicUrl'].presence || names["pic:#{jid}"] || names["pic:#{raw_jid}"],
      preview: last.present? ? WhatsappMentions.apply(text_of(last['message'], last['messageType']), last, people) : nil,
      from_me: key['fromMe'] == true,
      # The last message's id and, when it is ours, its tick, so the list
      # shows the same ✓ / ✓✓ / read as the thread, and a live tick
      # (WhatsappLive's status event, which names the message id) moves it.
      # Evolution's findChats carries Message.status, which messages.update
      # keeps current.
      last_id: key['id'].presence,
      status: (list_status(last['status']) if key['fromMe'] == true),
      at: timestamp(last['messageTimestamp']) || raw['updatedAt'],
      unread: raw['unreadCount'].to_i
    }
  end

  # A chat-list tick from Evolution's status ("DELIVERY_ACK"), or an official
  # number's, which the app's own copy keeps already as 'delivered'.
  def list_status(raw)
    STATUS[raw.to_s] || (raw.to_s if STATUS.value?(raw.to_s))
  end

  # Every group the number is in (EvolutionApi#groups, Evolution's
  # fetchAllGroups), as chat-list entries, for the list's "Groups" filter:
  # findChats only returns the latest chats, so a quiet group is not in it.
  # No preview or time: fetchAllGroups knows the group, not its messages.
  def groups(raw_groups)
    Array(raw_groups).filter_map do |g|
      next unless g.is_a?(Hash)

      jid = g['id'].to_s
      next unless jid.end_with?('@g.us') && jid.match?(JID)

      subject = g['subject'].to_s.strip.presence
      { jid: jid, jids: [jid], name: subject || 'Group', push_name: nil, unknown: subject.nil?, phone: nil,
        crm: false, group: true, picture: g['pictureUrl'].presence, size: g['size'].to_i, preview: nil,
        from_me: false, at: nil, unread: 0 }
    end.sort_by { |g| g[:name].downcase }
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

  # The groups among raw_chats that Evolution gives no real name.
  def unnamed_groups(raw_chats)
    raw_chats.filter_map do |raw|
      jid = raw['remoteJid'].to_s
      jid if jid.end_with?('@g.us') && !real_name?(raw['pushName'], jid)
    end.uniq
  end

  # Every group among raw_chats, those with no name first: the order
  # WhatsappGroupNames asks WhatsApp for their subjects in.
  def group_jids(raw_chats)
    unnamed_groups(raw_chats) | raw_chats.filter_map { |raw| raw['remoteJid'].to_s.presence }.select { |jid| jid.end_with?('@g.us') }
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
  # An edited message carries its new text and edited: true (.edits).
  # own_jids: the number's own address(es), to read edits of its own messages.
  # people: WhatsappMentions.labels, for group senders and @mentions.
  def messages(raw_messages, own_jids: [], people: {})
    raws = raw_messages.uniq { |raw| raw.dig('key', 'id') || raw.object_id }
    changed = edits(raws, own_jids)
    reacted = reactions(raws)
    revoked = revokes(raws)
    raws.filter_map { |raw| message(raw, people, own_jids) }.each do |m|
      m[:reactions] = reacted[m[:id]] if reacted[m[:id]]
      m[:deleted] = true if revoked.include?(m[:id])
      next unless (edit = changed[m[:id]])

      m[:edited] = true
      m[:text] = edit[:text] if edit[:text]
    end.sort_by { |m| m[:ts] }
  end

  # ── Reactions ────────────────────────────────────────────────────────────
  # A reaction is a message of its own (reactionMessage, 5,281 on one
  # production gateway) naming the message it reacts to; an empty emoji
  # takes the reaction back. Each person's newest reaction counts.
  #
  # { reacted-to id => [{ emoji:, count:, mine: }] }, the most used first.
  def reactions(raws)
    latest = {}
    raws.each do |raw|
      reaction = raw.dig('message', 'reactionMessage') if raw['message'].is_a?(Hash)
      next unless reaction.is_a?(Hash)

      target = reaction.dig('key', 'id').to_s
      key = raw['key'].is_a?(Hash) ? raw['key'] : {}
      next if target.empty?

      who = key['fromMe'] == true ? :me : (key['participant'].presence || raw['participant'].presence || key['remoteJid']).to_s
      ts = raw['messageTimestamp'].to_i
      prev = latest[[target, who]]
      latest[[target, who]] = { emoji: reaction['text'].to_s, ts: ts, mine: who == :me } if prev.nil? || ts >= prev[:ts]
    end
    latest.each_with_object({}) do |((target, _who), r), found|
      next if r[:emoji].empty?

      list = (found[target] ||= [])
      chip = list.find { |c| c[:emoji] == r[:emoji] } || (list << { emoji: r[:emoji], count: 0, mine: false }).last
      chip[:count] += 1
      chip[:mine] ||= r[:mine]
    end.transform_values { |list| list.sort_by { |c| -c[:count] } }
  end

  # ── Deletes ──────────────────────────────────────────────────────────────
  # "Delete for everyone" reaches Evolution as an update of the original:
  # a MessageUpdate with status DELETED (or key.deleted when deleted from
  # here). Older stores keep the protocolMessage (type 0, REVOKE) itself,
  # naming the original: ids of those originals.
  REVOKE_TYPES = [0, 'REVOKE'].freeze

  def revokes(raws)
    raws.filter_map do |raw|
      proto = raw.dig('message', 'protocolMessage') if raw['message'].is_a?(Hash)
      proto.dig('key', 'id').presence if proto.is_a?(Hash) && REVOKE_TYPES.include?(proto['type'])
    end.to_set
  end

  def deleted?(raw, updates)
    updates.include?('DELETED') || raw['status'].to_s == 'DELETED' || raw.dig('key', 'deleted') == true
  end

  # Edited from the dock (EvolutionApi#edit_message): Evolution rewrites its
  # copy with the new text and stamps it EDITED, rather than keeping the edit
  # as a message of its own (.edits).
  NOT_TICKS = %w[DELETED EDITED].freeze

  def edited?(raw, updates)
    updates.include?('EDITED') || raw['status'].to_s == 'EDITED'
  end

  # ── Edits ────────────────────────────────────────────────────────────────
  # WhatsApp sends an edit as a message of its own that names the original:
  #
  #   * now: secretEncryptedMessage (secretEncType 2, MESSAGE_EDIT), the new
  #     text AES-GCM encrypted with a key derived from the ORIGINAL message's
  #     messageContextInfo.messageSecret. Evolution 2.3.7 stores it as is.
  #   * older clients: protocolMessage type 14 (MESSAGE_EDIT) with the new
  #     text in plain editedMessage, sometimes wrapped in editedMessage.
  #
  # { original id => { text:, ts: } }, the newest edit of each. text is nil
  # when the edit cannot be read: the original's secret was not stored (often
  # so for messages sent through Evolution), or it is our own edit in a LID
  # chat, whose key needs our LID, which Evolution does not give out. The
  # original is then still marked edited, with its old text.
  EDIT_TYPES = [2, 'MESSAGE_EDIT'].freeze
  PROTOCOL_EDIT_TYPES = [14, 'MESSAGE_EDIT'].freeze
  EDIT_USE_CASE = 'Message Edit'

  def edits(raws, own_jids = [])
    by_id = raws.index_by { |raw| raw.dig('key', 'id') }
    raws.each_with_object({}) do |raw, found|
      edit = edit_of(raw, by_id, own_jids)
      next unless edit

      prev = found[edit[:id]]
      found[edit[:id]] = edit if prev.nil? || edit[:ts] >= prev[:ts]
    end
  end

  def edit_of(raw, by_id, own_jids)
    body = raw['message']
    return unless body.is_a?(Hash)

    ts = raw['messageTimestamp'].to_i
    if (secret = body['secretEncryptedMessage']).is_a?(Hash)
      return unless EDIT_TYPES.include?(secret['secretEncType'])

      id = secret.dig('targetMessageKey', 'id').to_s
      return if id.empty?

      { id: id, ts: ts, text: decrypt_edit(secret, by_id[id], own_jids) }
    else
      proto = protocol_edit(body)
      id = proto&.dig('key', 'id').to_s
      { id: id, ts: ts, text: text_of(proto['editedMessage']).presence } if proto && id.present?
    end
  end

  # A plain (older) edit's protocolMessage, or nil.
  def protocol_edit(body)
    proto = body['protocolMessage'] || body.dig('editedMessage', 'message', 'protocolMessage')
    proto if proto.is_a?(Hash) && PROTOCOL_EDIT_TYPES.include?(proto['type']) && proto['editedMessage'].is_a?(Hash)
  end

  # The edit's new text, or nil. The key is HKDF-SHA256 of the original's
  # messageSecret over original id + original sender + editor + use case;
  # only the author can edit, so both are the original's sender, by the
  # address it was sent under (a LID or a phone, either may be right, and
  # AES-GCM's tag tells which). Verified against a real edit on 2026-12-14.
  def decrypt_edit(secret, original, own_jids)
    msg_secret = bytes(original&.dig('message', 'messageContextInfo', 'messageSecret'))
    iv = bytes(secret['encIv'])
    payload = bytes(secret['encPayload'])
    return if msg_secret.blank? || iv.blank? || payload.to_s.bytesize <= 16

    id = secret.dig('targetMessageKey', 'id').to_s
    key = original['key'].is_a?(Hash) ? original['key'] : {}
    senders = key['fromMe'] == true ? Array(own_jids) : key.values_at('participant', 'participantAlt', 'remoteJid', 'remoteJidAlt')
    senders.filter_map { |j| bare_jid(j) }.uniq.each do |sender|
      plain = aes_gcm(OpenSSL::KDF.hkdf(msg_secret, salt: '', info: id + sender + sender + EDIT_USE_CASE,
                                        length: 32, hash: 'SHA256'), iv, payload)
      return edited_text(plain) if plain
    end
    nil
  rescue OpenSSL::OpenSSLError, ArgumentError
    nil
  end

  def aes_gcm(key, iv, payload)
    cipher = OpenSSL::Cipher.new('aes-256-gcm').decrypt
    cipher.key = key
    cipher.iv = iv
    cipher.auth_tag = payload.byteslice(-16, 16)
    cipher.auth_data = ''
    cipher.update(payload.byteslice(0, payload.bytesize - 16)) + cipher.final
  rescue OpenSSL::Cipher::CipherError
    nil
  end

  # A person's address without its device ("92300…:12@s.whatsapp.net"); nil
  # for a group, which never sends anything itself.
  def bare_jid(jid)
    jid = jid.to_s.sub(/:\d+@/, '@')
    jid if jid.match?(/\A[0-9]+@(s\.whatsapp\.net|lid)\z/)
  end

  # The decrypted edit is a WhatsApp Message proto:
  #   protocolMessage (12) { editedMessage (14) { the new message } }.
  # Read with a minimal protobuf walk (no .proto files here), for the kinds
  # that can be edited: text and a photo's or video's caption.
  EDITED_FIELDS = {
    1 => ->(v) { { 'conversation' => v.force_encoding('UTF-8').scrub } },
    6 => ->(m) { { 'extendedTextMessage' => { 'text' => proto_string(m, 1) } } },
    3 => ->(m) { { 'imageMessage' => { 'caption' => proto_string(m, 3) } } },
    9 => ->(m) { { 'videoMessage' => { 'caption' => proto_string(m, 7) } } }
  }.freeze

  def edited_text(plain)
    msg = proto_bytes(plain, 12) ? proto_bytes(proto_bytes(plain, 12), 14) : plain
    return unless msg

    EDITED_FIELDS.each do |field, body|
      value = proto_bytes(msg, field)
      next unless value

      text = text_of(body.call(value)).to_s.strip
      return text.presence if text.present?
    end
    nil
  rescue ArgumentError, RangeError, NoMethodError
    nil
  end

  # The first length-delimited value of field in a protobuf, or nil.
  def proto_bytes(data, field)
    data = data.to_s.b
    i = 0
    while i < data.bytesize
      tag, i = proto_varint(data, i)
      case tag & 7
      when 0 then _, i = proto_varint(data, i)
      when 1 then i += 8
      when 5 then i += 4
      when 2
        len, i = proto_varint(data, i)
        raise ArgumentError, 'truncated protobuf' if i + len > data.bytesize
        return data.byteslice(i, len) if (tag >> 3) == field

        i += len
      else raise ArgumentError, 'unknown protobuf wire type'
      end
    end
    nil
  end

  def proto_string(data, field)
    proto_bytes(data, field)&.force_encoding('UTF-8')&.scrub
  end

  def proto_varint(data, i)
    value = 0
    shift = 0
    loop do
      byte = data.getbyte(i) or raise ArgumentError, 'truncated protobuf'
      i += 1
      value |= (byte & 0x7f) << shift
      shift += 7
      break if byte < 0x80
      raise ArgumentError, 'protobuf varint too long' if shift > 63
    end
    [value, i]
  end

  # Bytes Evolution stores as base64, or as a { "0" => 255, … } object or an array.
  def bytes(raw)
    case raw
    when String then Base64.strict_decode64(raw)
    when Hash then raw.sort_by { |k, _| k.to_i }.map(&:last).pack('C*') if raw.keys.all? { |k| k.to_s.match?(/\A\d+\z/) }
    when Array then raw.pack('C*')
    end
  rescue ArgumentError, TypeError, RangeError
    nil
  end

  # A cloud number's records (WhatsappCloudApi, WhatsappCloudEvents) carry
  # the finished message under 'stored' instead of a WhatsApp proto: Meta's
  # payloads are already plain, and history comes back from WhatsappMessage.
  # own_jids: our own addresses, to tell a reply to one of our messages.
  def message(raw, people = {}, own_jids = [])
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
      author: (author_of(raw, people) if key['remoteJid'].to_s.end_with?('@g.us') && key['fromMe'] != true),
      text: WhatsappMentions.apply(text_of(body, raw['messageType']), raw, people),
      media: media?(body),
      kind: media_kind(body),
      file_name: unwrap(body).dig('documentMessage', 'fileName').presence,
      thumb: thumbnail(body),
      ts: ts,
      at: timestamp(ts),
      # EDITED / DELETED are no ticks: an edited message of ours was sent.
      status: STATUS[(updates - NOT_TICKS).last || raw['status']] || ('sent' if key['fromMe'] == true && edited?(raw, updates))
    }.merge({
      # A group member's address in the group (a reply's or reaction's key
      # names it), and where to write them on their own.
      participant: WhatsappMentions.sender(raw),
      sender: (private_jid(raw) if key['remoteJid'].to_s.end_with?('@g.us') && key['fromMe'] != true),
      quote: quote_of(raw, people, own_jids),
      # A document's card in the dock: "PDF · 3 pages · 1.2 MB".
      doc: document_of(body),
      location: location_of(body),
      contacts: contacts_of(body),
      deleted: (true if deleted?(raw, updates)),
      edited: (true if edited?(raw, updates))
    }.compact)
  end

  # Where to write a group member on their own ("Message privately"): their
  # number's chat when the message names it (key.participantAlt), else their
  # LID, which Evolution also sends to.
  def private_jid(raw)
    key = raw['key'].is_a?(Hash) ? raw['key'] : {}
    [key['participantAlt'], raw['participantAlt'], WhatsappMentions.sender(raw)]
      .map { |j| bare_jid(j) }.compact.min_by { |j| j.end_with?('@s.whatsapp.net') ? 0 : 1 }
  end

  # The message a reply quotes, as WhatsApp keeps it beside the reply
  # (contextInfo: stanzaId, participant, a copy of quotedMessage; about
  # 34,600 replies on one production gateway). author: the quoted sender's
  # label when it is someone else; the dock names a chat's other side itself.
  QUOTE_LENGTH = 200

  def quote_of(raw, people = {}, own_jids = [])
    info = WhatsappMentions.context_info(raw)
    quoted = info['quotedMessage'] if info
    return unless quoted.is_a?(Hash) && info['stanzaId'].present?

    sender = info['participant'].to_s
    mine = sender.present? && Array(own_jids).filter_map { |j| bare_jid(j) }.include?(bare_jid(sender))
    {
      id: info['stanzaId'].to_s,
      text: text_of(quoted).to_s.truncate(QUOTE_LENGTH),
      kind: media_kind(quoted),
      from_me: mine,
      author: (people[sender] unless mine)
    }.compact
  end

  # A document's details for its card: { mime:, size: (bytes), pages: }.
  # fileLength comes as a number, a string, or protobuf's { low:, high: }
  # pair. Its caption is in the message's text, after the file name (text_of).
  def document_of(body)
    doc = unwrap(body)['documentMessage']
    return unless doc.is_a?(Hash)

    length = doc['fileLength']
    size = length.is_a?(Hash) ? (length['low'].to_i & 0xffffffff) + (length['high'].to_i << 32) : length.to_i
    pages = doc['pageCount'].to_i
    { mime: doc['mimetype'].to_s.split(';').first.to_s.strip.downcase.presence,
      size: (size if size.positive?), pages: (pages if pages.positive?) }.compact.presence
  end

  # A shared location (5,831 on one production gateway), for a map link.
  def location_of(body)
    inner = unwrap(body)
    loc = inner['locationMessage'] || inner['liveLocationMessage']
    return unless loc.is_a?(Hash)

    lat = Float(loc['degreesLatitude'], exception: false)
    lng = Float(loc['degreesLongitude'], exception: false)
    return unless lat && lng

    { lat: lat, lng: lng, name: loc['name'].to_s.strip.presence, address: loc['address'].to_s.strip.presence,
      live: inner.key?('liveLocationMessage') }.compact
  end

  # The people a contact card shares (contactMessage, or several in a
  # contactsArrayMessage): [{ name:, number:, phone: }]. number: as the card
  # writes it; phone: international digits, from WhatsApp's waid= or a
  # "+"-number, nil when the card has only a local number.
  MAX_CARDS = 10

  def contacts_of(body)
    inner = unwrap(body)
    cards = if inner['contactMessage'].is_a?(Hash) then [inner['contactMessage']]
            elsif inner['contactsArrayMessage'].is_a?(Hash) then Array(inner.dig('contactsArrayMessage', 'contacts'))
            end
    return if cards.blank?

    cards.grep(Hash).first(MAX_CARDS).map do |card|
      vcard = card['vcard'].to_s
      tel = vcard.lines.find { |l| l.match?(/\A(item\d+\.)?TEL/i) }.to_s.strip
      number = tel.split(':', 2).last.to_s.strip.presence if tel.present?
      phone = tel[/waid=(\d{6,15})/i, 1] || (number.delete('^0-9') if number&.start_with?('+'))
      name = card['displayName'].to_s.strip.presence || vcard[/^FN:(.+)$/, 1]&.strip
      { name: name || number || 'Contact', number: number, phone: phone.presence }.compact
    end
  end

  # A group message's sender as WhatsApp shows them: the name saved for their
  # number (the CRM's, else the phone's), else the name they gave themselves, else the number or the name
  # their contact carries (people: WhatsappMentions.labels). Evolution fills a
  # missing name with the sender's LID digits (156,461 group messages on one
  # production gateway), which is no name: nil when nothing better is known.
  def author_of(raw, people = {})
    sender = WhatsappMentions.sender(raw)
    label = people[sender] if sender
    own = raw['pushName'].to_s.strip if real_name?(raw['pushName'], sender.to_s)
    crm = label unless label.nil? || label.start_with?('+', '~')
    crm || own.presence || label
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
    elsif (m = body['liveLocationMessage']) then "📍 #{m['caption'].presence || 'Live location'}"
    elsif (m = body['locationMessage']) then "📍 #{[m['name'], m['address']].map { |v| v.to_s.strip.presence }.compact.first || 'Location'}"
    elsif (m = body['contactMessage']) then "👤 #{m['displayName'].presence || 'Contact'}"
    elsif body['contactsArrayMessage'] then '👤 Contacts'
    elsif (m = body['pollCreationMessage'] || body['pollCreationMessageV3']) then "📊 #{m['name']}"
    elsif (m = body['reactionMessage']) then "Reacted #{m['text']}"
    elsif (m = body['buttonsResponseMessage']) then m['selectedDisplayText'].to_s
    elsif (m = body['listResponseMessage']) then m['title'].to_s
    # A chat's last message can be an edit or a delete (see .edits): its
    # preview says so rather than "Secretencrypted" / "Protocol".
    elsif (m = protocol_edit(body)) then text_of(m['editedMessage']).presence || '✏️ Message edited'
    elsif body['secretEncryptedMessage'] then '✏️ Message edited'
    elsif (m = body['protocolMessage']).is_a?(Hash) && [0, 'REVOKE'].include?(m['type']) then '🚫 Message deleted'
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
    inner = unwrap(body)
    media = inner['imageMessage'] || inner['videoMessage'] || inner['locationMessage'] || inner['liveLocationMessage']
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
  # associatedChildMessage: one photo or video of an album (7,408 on one
  # production gateway, 2026-12-15), shown as "Associatedchild" before.
  WRAPPERS = %w[ephemeralMessage viewOnceMessage viewOnceMessageV2 documentWithCaptionMessage
                associatedChildMessage].freeze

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
    ((body.keys | unwrap(body).keys) & %w[imageMessage videoMessage audioMessage documentMessage documentWithCaptionMessage stickerMessage]).any?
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
