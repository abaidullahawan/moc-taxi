# frozen_string_literal: true

# "Sync chat history" on Settings → WhatsApp (WhatsappNumbersController#
# sync_history) for a QR-linked number: copies the phone's chats into the
# app's own WhatsappMessage table once it has been paired again.
#
# WhatsApp hands a linked device a phone's history only when it pairs, and
# only all of it when the device asks (EvolutionApi#sync_full_history). So the
# button unlinks the number and records the request (.request!). When the
# settings page next sees the number linked (#status), .linked! queues this
# a few times: the history comes in over several minutes, more on a phone with
# years of chats, and saving again only re-merges what is already saved.
#
# The chat dock reads the gateway directly and shows the older chats as soon
# as they arrive; this is for the lead page's WhatsApp card, which reads the
# app's copy (WhatsappChatsController#lead_history) back to its window.
#
# Without the tenant lock: central whatsapp_* tables and the gateway only.
class WhatsappHistoryBackfillJob < ApplicationJob
  queue_as :default
  self.tenant_lock = false
  sidekiq_options retry: false if respond_to?(:sidekiq_options)

  # How long after pairing each copy runs.
  RUNS_AFTER = [3.minutes, 20.minutes, 1.hour].freeze
  # How long a request waits for the phone to be paired again.
  REQUESTED_FOR = 1.day

  def self.request!(number)
    SharedCache.write(key(:requested, number), true, expires_in: REQUESTED_FOR)
  end

  # Called when the number is seen linked. Queues the copies once per request:
  # deleting the mark is atomic, so two pollers cannot both queue them.
  def self.linked!(number)
    return unless SharedCache.delete(key(:requested, number)).to_i.positive?

    SharedCache.write(key(:copying, number), true, expires_in: RUNS_AFTER.max + 5.minutes)
    RUNS_AFTER.each { |wait| set(wait: wait).perform_later(number.id) }
  end

  # A search on number (WhatsappMessageSearch) finds only what was copied:
  # what the gateway holds from before the copy, groups above all, is copied
  # once, by the first search. after: numbers searched together take turns,
  # so the gateway is not read for all of them at once.
  SEARCH_ONCE = 30.days
  SEARCH_TURN = 20.minutes

  def self.for_search!(number, after: 0)
    return if number.cloud? || !WhatsappGroupMessage.table_exists? || SharedCache.exist?(key(:searched, number))

    SharedCache.write(key(:searched, number), true, expires_in: SEARCH_ONCE)
    set(wait: after * SEARCH_TURN).perform_later(number.id)
  rescue StandardError => e
    Rails.logger.warn("[WhatsappHistoryBackfill] #{number.instance}: not queued: #{e.class}")
  end

  # Whether "Sync chat history" is waiting for the phone to be paired again.
  def self.requested?(number)
    SharedCache.exist?(key(:requested, number))
  end

  # Whether the card should say the older chats are still being copied.
  def self.copying?(number)
    SharedCache.exist?(key(:copying, number))
  end

  def self.key(kind, number)
    "whatsapp-history-backfill-#{kind}/#{number.instance}"
  end

  def perform(number_id)
    number = WhatsappNumber.find_by(id: number_id)
    return unless number && !number.cloud? && EvolutionApi.configured? && number.gateway.connected?

    chats, saved = WhatsappMessage.backfill(
      number, since: WhatsappChatsController::HISTORY_WINDOW.ago,
              chat_limit: WhatsappChatList::EVERY,
              on_error: ->(jid, e) { Rails.logger.warn("[WhatsappHistoryBackfill] #{number.instance} #{jid}: #{e.message}") }
    )
    Rails.logger.info("[WhatsappHistoryBackfill] #{number.instance}: #{chats} chats, #{saved} messages saved")
  rescue EvolutionApi::Error => e
    Rails.logger.warn("[WhatsappHistoryBackfill] #{number&.instance}: #{e.message}")
  end
end
