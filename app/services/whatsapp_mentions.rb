# frozen_string_literal: true

# @mentions in group messages. WhatsApp names a mentioned member by their
# private LID now: the text carries "@<LID digits>" and contextInfo's
# mentionedJid the LID ("2324…@lid"). The phone app shows the saved name or
# the number in its place; shown as sent, the dock printed a 15-digit code
# (1,519 messages on one production number, 2026-12-14).
#
# A mention reads as WhatsApp would show it: the CRM name for the member's
# number (WhatsappInbox.crm_names), else the one saved in the phone
# (WhatsappPhonebook), else the number, else "~" and the name
# they gave themselves. A member none of that is known for keeps the digits.
#
# A LID's number is learnt from messages, which carry the sender's number
# beside their LID (key.participantAlt in a group, key.remoteJidAlt in a
# chat), and kept (.remember) where the dock's other LID lookups read it
# (WhatsappChatsController#lid_phones, WhatsappAutoLead): members who once
# wrote in a group get named when mentioned, and their own chats get a number.
module WhatsappMentions
  LID_TTL = 30.days
  PAIRS = [%w[participant participantAlt], %w[remoteJid remoteJidAlt]].freeze

  module_function

  # Every address the messages mention, their group senders and the authors
  # of the messages they reply to: all are shown by name (WhatsappInbox.
  # author_of names a sender, WhatsappInbox.quote a reply's author, with these).
  def jids(raws)
    Array(raws).flat_map { |raw| mentioned(raw) + [sender(raw), quoted_sender(raw)].compact }.uniq
  end

  # Who wrote the message this one replies to (contextInfo.participant).
  def quoted_sender(raw)
    info = context_info(raw)
    jid = info['participant'].to_s if info && info['quotedMessage'].is_a?(Hash)
    jid if jid&.match?(WhatsappInbox::JID)
  end

  # A group message's sender (key.participant; Evolution sometimes keeps it
  # beside the key instead). nil for our own messages and outside groups.
  def sender(raw)
    return unless raw.is_a?(Hash) && raw['key'].is_a?(Hash)

    key = raw['key']
    return if key['fromMe'] == true || !key['remoteJid'].to_s.end_with?('@g.us')

    jid = (key['participant'].presence || raw['participant']).to_s
    jid if jid.match?(WhatsappInbox::JID)
  end

  # The addresses one message mentions. Evolution keeps contextInfo beside
  # the message; a webhook's raw message has it inside the message itself.
  def mentioned(raw)
    info = context_info(raw)
    Array(info && info['mentionedJid']).map(&:to_s).select { |jid| jid.match?(WhatsappInbox::JID) }
  end

  # A message's contextInfo (mentions, the message it replies to), or nil.
  def context_info(raw)
    return unless raw.is_a?(Hash)

    info = raw['contextInfo'] if raw['contextInfo'].is_a?(Hash) && raw['contextInfo'].any?
    if info.nil? && raw['message'].is_a?(Hash)
      body = WhatsappInbox.unwrap(raw['message'])
      info = body.values.find { |v| v.is_a?(Hash) && v['contextInfo'].is_a?(Hash) }&.dig('contextInfo')
    end
    info
  end

  # { lid => phone } for the LIDs the messages' keys name a number beside.
  def lid_phones(raws)
    Array(raws).each_with_object({}) do |raw, found|
      key = raw['key'] if raw.is_a?(Hash)
      next unless key.is_a?(Hash)

      PAIRS.each do |lid_field, alt_field|
        lid = key[lid_field].to_s
        phone = WhatsappInbox.phone_of(key[alt_field])
        found[lid] = phone if phone && lid.end_with?('@lid') && lid.match?(WhatsappInbox::JID)
      end
    end
  end

  # Keeps what the messages tell about LIDs' numbers, for a month.
  def remember(instance, raws)
    lid_phones(raws).each { |lid, phone| WhatsappCache.store.write(cache_key(instance, lid), phone, expires_in: LID_TTL) }
  rescue StandardError => e
    Rails.logger.warn("[WhatsappMentions] #{instance}: numbers not kept: #{e.class}: #{e.message}")
  end

  def cache_key(instance, lid)
    "whatsapp-lid/#{instance}/#{lid}"
  end

  # { jid => what a mention of it reads as }, for the jids anything is known of.
  # names: WhatsappInbox.contact_names; crm_names: { last 10 digits => name },
  # with contacts saved from the dock as "contact:<last 10>" winning;
  # saved: WhatsappPhonebook.names.
  def labels(jids, lid_phones: {}, names: {}, crm_names: {}, saved: {})
    jids.each_with_object({}) do |jid, out|
      phone = WhatsappInbox.phone_of(jid) || lid_phones[jid].presence
      crm = (crm_names["contact:#{phone.last(10)}"].presence || crm_names[phone.last(10)]) if phone
      own = names[jid]
      kept = saved["#{phone}@s.whatsapp.net"] || saved[jid]
      label = crm.presence || kept || ("+#{phone}" if phone) || ("~#{own}" if own.present?)
      out[jid] = label if label
    end
  end

  # For a live message (WhatsappLive), off any tenant database: the numbers
  # kept so far and the contacts the dock last read, without CRM names.
  def cached_labels(instance, raw)
    jids = jids([raw])
    return {} if jids.empty? || instance.blank?

    keys = jids.select { |jid| jid.end_with?('@lid') }.to_h { |lid| [lid, cache_key(instance, lid)] }
    kept = keys.empty? ? {} : WhatsappCache.store.read_multi(*keys.values)
    phones = keys.to_h { |lid, k| [lid, kept[k]] }.merge(lid_phones([raw]))
    names = WhatsappInbox.contact_names(WhatsappCache.store.read("whatsapp-contacts/#{instance}"))
    labels(jids, lid_phones: phones, names: names, saved: WhatsappPhonebook.names(instance))
  rescue StandardError => e
    Rails.logger.warn("[WhatsappMentions] #{instance}: live mentions not named: #{e.class}: #{e.message}")
    {}
  end

  # text with each mention labels knows replaced ("@2324…" → "@Bilal").
  def apply(text, raw, labels)
    return text if text.blank? || labels.blank?

    mentioned(raw).reduce(text) do |out, jid|
      label = labels[jid]
      next out unless label

      out.gsub(/@#{Regexp.escape(jid.split('@').first)}(?!\d)/) { "@#{label}" }
    end
  end
end
