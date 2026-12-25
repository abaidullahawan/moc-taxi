# frozen_string_literal: true

# Evolution's chat list (findChats), kept between list loads until the number
# has news. findChats sorts every message the number ever had, whatever take:
# says (3+ s for a number with 130,000 on production, see
# doc/evolution-message-indexes.sql), and the dock loads the list on every
# page open and number switch. The list only moves when a message comes in
# or goes out, which Evolution's webhook reports (WhatsappEventsEndpoint →
# .changed); a list asked for before the number's latest news is not used.
#
# Only with the webhook on (WhatsappLive.enabled?): without it nothing would
# say the list moved. An official number's list is the app's own database
# (WhatsappCloudApi#chats), cheap already: never kept.
module WhatsappChatList
  TTL = 10.minutes
  # The webhook events that change what findChats returns. Ticks
  # (messages.update) do not: the list shows no ticks.
  NEWS = %w[messages.upsert send.message connection.update].freeze
  # Chats a page. A busy number fills one in under two hours (Rawahel,
  # 2026-12-17), so the dock asks for older pages as the list is scrolled.
  PER = 60
  # Each older page also takes the OVERLAP chats before it: chats that moved
  # up since the last page push the rest down, and without it one could fall
  # between two pages. The dock drops the repeats.
  OVERLAP = 5

  module_function

  # How old a kept list may be for a dock asking again on its own (liveCheck):
  # the webhook that should say the list moved may be what is broken.
  CHECK_AGE = 1.minute

  # The number's chats on list page n (1 the newest): page 1 is .fetch
  # (kept until news, max_age: at most); an older one is asked for each time.
  def page(gateway, n, max_age: TTL)
    return fetch(gateway, max_age: max_age) if n <= 1

    gateway.chats(limit: PER + OVERLAP, skip: (PER * (n - 1)) - OVERLAP)
  end

  # Whether page n came back full, so there may be older chats still.
  def more?(raw, n)
    raw.size >= (n <= 1 ? PER : PER + OVERLAP)
  end

  def fetch(gateway, max_age: TTL)
    return gateway.chats(limit: PER) unless gateway.is_a?(EvolutionApi) && WhatsappLive.enabled?

    kept = WhatsappCache.store.read(key(gateway.instance))
    return kept[:chats] if kept.is_a?(Hash) && kept[:at].to_f > [news_at(gateway.instance), max_age.ago.to_f].max

    # Stamped before asking: news arriving while findChats runs is newer
    # than this list, so the next load asks again.
    at = Time.now.to_f
    chats = gateway.chats(limit: PER)
    WhatsappCache.store.write(key(gateway.instance), { at: at, chats: chats }, expires_in: TTL)
    chats
  end

  # Every chat the number has, not only the latest ones: for the label chips
  # (WhatsappChatsController#labelled), which must find a labelled chat
  # however long ago it last moved. Costs findChats about what the latest
  # list does (it sorts every message either way), plus a bigger answer.
  # Kept EVERY_TTL whatever the news: a chat new since then is in the
  # latest list, which the dock shows beside it.
  #
  # wait: false, for the search: a copy up to EVERY_STALE old is answered with
  # at once, the number's latest chats added, and read again behind it
  # (WhatsappChatListJob), so a search does not wait for findChats.
  EVERY = 5000
  EVERY_TTL = 10.minutes
  EVERY_STALE = 3.hours
  # How old the copy may get while the number's list is being looked at (.warm).
  EVERY_WARM = 1.hour

  def every(gateway, wait: true)
    return gateway.chats(limit: EVERY) unless gateway.is_a?(EvolutionApi)

    kept = kept_every(gateway.instance)
    age = kept ? Time.now.to_f - kept[:at].to_f : Float::INFINITY
    return kept[:chats] if age < EVERY_TTL
    return read_every(gateway) if wait || age > EVERY_STALE

    renew(gateway.instance)
    latest = WhatsappCache.store.read(key(gateway.instance))
    latest = latest.is_a?(Hash) ? latest[:chats] : []
    (latest + kept[:chats]).uniq { |chat| chat['remoteJid'] }
  end

  # Asks the gateway for every chat now, and keeps them.
  def read_every(gateway)
    at = Time.now.to_f
    chats = gateway.chats(limit: EVERY)
    WhatsappCache.store.write(every_key(gateway.instance), { at: at, chats: chats }, expires_in: EVERY_STALE)
    chats
  end

  # When the copy .every answers with was read; now when there is none.
  def every_read_at(instance)
    Time.zone.at(kept_every(instance)&.dig(:at) || Time.now.to_f)
  end

  # The number's list was opened: a search may follow, so have .every's copy
  # ready for it.
  def warm(gateway)
    return unless gateway.is_a?(EvolutionApi)

    kept = kept_every(gateway.instance)
    renew(gateway.instance) unless kept && kept[:at].to_f > EVERY_WARM.ago.to_f
  end

  # Queues one reading of .every's copy, at most one a minute per number.
  # Never fails the request: without it the search reads the list itself.
  def renew(instance)
    asked = "#{every_key(instance)}/asked"
    return if WhatsappCache.store.exist?(asked)

    WhatsappCache.store.write(asked, true, expires_in: 1.minute)
    WhatsappChatListJob.perform_later(instance)
  rescue StandardError => e
    Rails.logger.warn("[WhatsappChatList] #{instance}: not queued: #{e.class}")
  end

  def kept_every(instance)
    kept = WhatsappCache.store.read(every_key(instance))
    kept if kept.is_a?(Hash)
  end

  def every_key(instance)
    "#{key(instance)}/every"
  end

  # From WhatsappEventsEndpoint, for every webhook body.
  def changed(instance, body)
    return unless NEWS.include?(body['event'].to_s)

    WhatsappCache.store.write(news_key(instance), Time.now.to_f, expires_in: TTL)
  end

  def news_at(instance)
    WhatsappCache.store.read(news_key(instance)).to_f
  end

  def key(instance)
    "whatsapp-chat-list/#{instance}"
  end

  def news_key(instance)
    "whatsapp-chat-list/#{instance}/news"
  end
end
