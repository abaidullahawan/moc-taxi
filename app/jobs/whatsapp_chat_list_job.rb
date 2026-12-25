# frozen_string_literal: true

# Reads every chat a number has again (WhatsappChatList.every) for the chat
# dock's search, so nobody waits for it: seconds on a number with a long
# history. Queued by WhatsappChatList.renew. The gateway only, no tenant.
class WhatsappChatListJob < ApplicationJob
  queue_as :default
  self.tenant_lock = false
  sidekiq_options retry: false if respond_to?(:sidekiq_options)

  def perform(instance)
    return unless EvolutionApi.configured?

    WhatsappChatList.read_every(EvolutionApi.new(instance))
  rescue EvolutionApi::Error => e
    Rails.logger.warn("[WhatsappChatList] #{instance}: #{e.message}")
  end
end
