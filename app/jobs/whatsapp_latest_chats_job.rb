# frozen_string_literal: true

# Reads a number's newest chats again (WhatsappChatList.read_behind) for the
# chat docks, which show the list kept before it meanwhile. Queued by
# WhatsappChatList.refresh, one at a time per number. The gateway only, no
# tenant.
#
# A queue of its own: someone is looking at the list, and `default` is often
# full of WhatsappMediaBackfillJob, 40 s each on production (2026-12-30).
class WhatsappLatestChatsJob < ApplicationJob
  queue_as :whatsapp
  self.tenant_lock = false
  sidekiq_options retry: false if respond_to?(:sidekiq_options)

  def perform(instance)
    return unless EvolutionApi.configured?

    WhatsappChatList.read_behind(EvolutionApi.new(instance))
  rescue EvolutionApi::Error => e
    Rails.logger.warn("[WhatsappChatList] #{instance}: #{e.message}")
  end
end
