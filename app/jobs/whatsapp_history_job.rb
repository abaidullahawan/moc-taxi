# frozen_string_literal: true

# Tops up the app's saved copy of WhatsApp chats (WhatsappMessage) with a
# lead's phones, for the lead page's WhatsApp card
# (WhatsappChatsController#lead_history).
#
# The card used to do this in its own request: one gateway read per linked
# number and phone (five the first time), 1.5 s on average and up to 46 s,
# while production's only web worker -- and every other user -- waited
# (production.log, 2026-11-18). The card now answers from the saved copy at
# once, queues this, and reloads itself while .running? says it is not done.
#
# Without the tenant lock: it reads and writes only the central whatsapp_*
# tables and the gateway, never a tenant database. Not retried: the next
# card load after TOP_UP_EVERY tries again.
#
# Its claims and marks are in SharedCache (Redis), not Rails.cache: a company
# switch empties Rails.cache, and on production that wiped them within
# seconds, so every poll of the card queued another top-up.
class WhatsappHistoryJob < ApplicationJob
  queue_as :default
  self.tenant_lock = false
  sidekiq_options retry: false if respond_to?(:sidekiq_options)

  # A number and phone topped up within this are read from the saved copy
  # only; the gateway's webhook saves new messages as they come.
  TOP_UP_EVERY = 10.minutes
  # How long the card waits on a queued top-up before showing what it has.
  RUNNING_FOR = 2.minutes
  # Reads per number and phone: all of the window the first time a phone is
  # read (remembered for SYNCED_FOR), the newest page after that.
  FULL_PAGES = 10
  PER_PAGE = 100
  SYNCED_FOR = 30.days
  # After a number is paired (again), how long WhatsApp may take to hand the
  # gateway the phone's history (EvolutionApi#sync_full_history). Until a full
  # read has run this long after pairing, the next top-up reads it all again.
  HISTORY_ARRIVES_WITHIN = 1.hour

  # Called when pairing starts (EvolutionApi#connect). A phone read before then
  # only saw what the gateway had, so its full read is due again: a number
  # linked without the full history and relinked would otherwise keep reading
  # the newest page only, and its older messages would never be saved.
  def self.relinked!(instance)
    SharedCache.write("whatsapp-history-linked/#{instance}", Time.current.to_i,
                      expires_in: SYNCED_FOR + HISTORY_ARRIVES_WITHIN)
  end

  # Whether the next top-up of this number and phone reads the whole window:
  # never read, or not read since its pairing's history had time to arrive.
  # A mark written before marks held the time (true) counts as read long ago.
  def self.full_read_due?(number, phone)
    synced_at = SharedCache.read(key(:synced, number, phone))
    return true if synced_at.nil?

    linked_at = SharedCache.read("whatsapp-history-linked/#{number.instance}")
    return false unless linked_at

    (synced_at.is_a?(Integer) ? synced_at : 0) < linked_at.to_i + HISTORY_ARRIVES_WITHIN.to_i
  end

  # Claims the number and phone pairs not topped up within TOP_UP_EVERY and
  # queues one job for them. pairs: [[WhatsappNumber, phone], ...].
  def self.queue_for(pairs, since)
    claimed = pairs.select do |number, phone|
      SharedCache.write(key(:claimed, number, phone), true, expires_in: TOP_UP_EVERY, unless_exist: true)
    end
    return if claimed.empty?

    claimed.each { |number, phone| SharedCache.write(key(:running, number, phone), true, expires_in: RUNNING_FOR) }
    perform_later(claimed.map { |number, phone| [number.id, phone] }, since.iso8601)
  rescue StandardError => e
    # Redis down: the card still shows the saved copy.
    Rails.logger.warn("[WhatsappHistoryJob] not queued: #{e.class}: #{e.message}")
    claimed&.each { |number, phone| SharedCache.delete(key(:running, number, phone)) }
  end

  def self.running?(pairs)
    pairs.any? { |number, phone| SharedCache.exist?(key(:running, number, phone)) }
  end

  # The last top-up's failure for each pair, for the card's notes.
  def self.errors(pairs)
    pairs.filter_map { |number, phone| SharedCache.read(key(:error, number, phone)) }.uniq
  end

  def self.key(kind, number, phone)
    instance = number.respond_to?(:instance) ? number.instance : number
    # -1y: marks from when the window was 3 months do not count for a year's.
    kind == :synced ? "whatsapp-history-synced-1y/#{instance}/#{phone}" : "whatsapp-history-#{kind}/#{instance}/#{phone}"
  end

  def perform(pairs, since)
    since = Time.zone.iso8601(since)
    numbers = WhatsappNumber.where(id: pairs.map(&:first)).index_by(&:id)
    pairs.each do |number_id, phone|
      number = numbers[number_id]
      next unless number

      top_up(number, phone, since)
    end
  ensure
    # Done (or failed): the card stops waiting. A number removed meanwhile
    # leaves its pair's mark to expire after RUNNING_FOR.
    pairs.each do |number_id, phone|
      number = numbers&.[](number_id)
      SharedCache.delete(self.class.key(:running, number, phone)) if number
    end
  end

  private

  def top_up(number, phone, since)
    full = self.class.full_read_due?(number, phone)
    raw = WhatsappMessage.fetch_history(number.gateway, "#{phone}@s.whatsapp.net", since,
                                        pages: full ? FULL_PAGES : 1, per: PER_PAGE)
    WhatsappMessage.store(number, raw, phone: phone)
    SharedCache.write(self.class.key(:synced, number, phone), Time.current.to_i, expires_in: SYNCED_FOR) if full
    SharedCache.delete(self.class.key(:error, number, phone))
  rescue EvolutionApi::Error => e
    SharedCache.write(self.class.key(:error, number, phone), "#{number.label}: #{e.message} (showing saved messages)",
                      expires_in: TOP_UP_EVERY)
  end
end
