# frozen_string_literal: true

# Evolution's unread counts, corrected for what the dock has read
# (WhatsappReadMarks): a chat read up to its last message has none; one with
# messages since has only those, counted from its latest messages (a few chats
# per load at most, as each costs a gateway call).
#
# A chat's latest messages are kept until the chat has another last message.
# Until 2026-12-31 every list load asked for them again, 4 s in the web worker
# on a busy number, once a minute for each open dock. WhatsappLatestChatsJob
# reads them along with the list (.warm), so the dock's request finds them kept.
module WhatsappUnread
  RECOUNT_LIMIT = 5
  LATEST = 20
  TTL = 1.day

  module_function

  # chats (WhatsappInbox.chats), each :unread corrected in place.
  def correct(gateway, chats)
    marks = WhatsappReadMarks.for(gateway.instance)
    return chats if marks.empty?

    recount = [] # [chat, read until]
    chats.each do |chat|
      next unless chat[:unread].to_i.positive?

      read_until = WhatsappReadMarks.read_until(marks, chat[:jids])
      next unless read_until

      last_at = Time.zone.parse(chat[:at].to_s)&.to_i
      if last_at && last_at <= read_until
        chat[:unread] = 0
      elsif recount.size < RECOUNT_LIMIT
        recount << [chat, read_until]
      end
    end
    return chats if recount.empty?

    latest = latest_messages(gateway, recount.map(&:first))
    recount.each do |chat, read_until|
      newer = chat[:jids].flat_map { |jid| latest[jid] }.uniq { |m| m[:id] }
                         .count { |m| !m[:from_me] && m[:at] > read_until }
      chat[:unread] = [chat[:unread], newer].min
    end
    chats
  end

  # Reads ahead what .correct will need for raw (findChats). Never fails the
  # job: whatever is missing, the dock's request asks for itself.
  def warm(gateway, raw)
    contacts = WhatsappChatsController.cached_contacts(gateway)
    phones = WhatsappInbox.contact_lid_phones(contacts)
                          .merge(kept_lid_phones(gateway.instance, WhatsappInbox.unresolved_lids(raw)))
    correct(gateway, WhatsappInbox.chats(raw, contacts, lid_phones: phones))
  rescue StandardError => e
    Rails.logger.warn("[WhatsappUnread] #{gateway.instance}: not read ahead: #{e.class}: #{e.message}")
  end

  # { jid => [{ id:, from_me:, at: }] } for every address of chats, those not
  # kept asked of the gateway all at once. A gateway error is raised.
  def latest_messages(gateway, chats)
    stamps = chats.each_with_object({}) { |chat, all| chat[:jids].each { |jid| all[jid] = [chat[:last_id], chat[:at].to_s] } }
    # An official number's messages are the app's own database: cheap, and a
    # new thread would read it without the request's tenant connection.
    return stamps.to_h { |jid, _| [jid, read(gateway, jid)] } unless gateway.is_a?(EvolutionApi)

    keys = stamps.keys.index_with { |jid| "whatsapp-recent/#{gateway.instance}/#{jid}" }
    kept = WhatsappCache.store.read_multi(*keys.values)
    found = stamps.filter_map { |jid, stamp| [jid, kept[keys[jid]][:messages]] if kept.dig(keys[jid], :stamp) == stamp }.to_h
    fresh = read_together(gateway, stamps.keys - found.keys)
    fresh.each do |jid, messages|
      next if stamps[jid].first.blank? # nothing to tell a later message by

      WhatsappCache.store.write(keys[jid], { stamp: stamps[jid], messages: messages }, expires_in: TTL)
    end
    found.merge(fresh)
  end

  def read_together(gateway, jids)
    return jids.to_h { |jid| [jid, read(gateway, jid)] } if jids.size < 2

    threads = jids.map do |jid|
      Thread.new do
        Thread.current.report_on_exception = false
        [jid, read(gateway, jid)]
      end
    end
    # The threads only make HTTP calls; let them load code meanwhile.
    ActiveSupport::Dependencies.interlock.permit_concurrent_loads { threads.map(&:value) }.to_h
  end

  def read(gateway, jid)
    gateway.messages(jid, per: LATEST).map do |m|
      { id: m.dig('key', 'id'), from_me: m.dig('key', 'fromMe') == true, at: m['messageTimestamp'].to_i }
    end
  end

  # The phones already learnt for lids (WhatsappChatsController#lid_phones).
  def kept_lid_phones(instance, lids)
    return {} if lids.empty?

    keys = lids.index_with { |lid| "whatsapp-lid/#{instance}/#{lid}" }
    kept = WhatsappCache.store.read_multi(*keys.values)
    keys.filter_map { |lid, k| [lid, kept[k]] if kept[k].present? }.to_h
  end
end
