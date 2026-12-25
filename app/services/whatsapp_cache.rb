# frozen_string_literal: true

# The WhatsApp code's own cache: chat lists, label maps, groups, LID → phone
# answers, contacts, the dock's own edits. A file store of its own under
# tmp/cache/whatsapp, shared by every process on the host (web and Sidekiq)
# and, as tmp/cache is a Capistrano linked dir, kept across deploys.
# Production's Rails.cache is tmp/cache/rails, so emptying it leaves this be.
# Tests use tmp/whatsapp_cache_test: their Rails.cache is all of tmp/cache.
#
# Not Rails.cache: ApplicationRecord.set_connection empties Rails.cache on
# every company switch, which on production (2026-12-16) was every couple
# of minutes -- its oldest file was 2 minutes old. So a label chip read
# thousands of chats' labels again on nearly every click, the 5,000-chat
# list (3+ s from the gateway) and every group were asked for again, and a
# 30-day answer lived minutes. Every key here names its number's instance
# (or the company), which belongs to one company, so nothing in it can leak
# into another company's request the way Rails.cache's tenantless keys
# could -- which is why that one is emptied.
#
# Not SharedCache (Redis, JSON): values here are big (a number's whole chat
# list) and keep symbol keys.
module WhatsappCache
  module_function

  def store
    @store ||= ActiveSupport::Cache::FileStore.new(
      Rails.env.test? ? Rails.root.join('tmp', 'whatsapp_cache_test') : Rails.root.join('tmp', 'cache', 'whatsapp')
    )
  end

  # Drops everything kept for instance, whose gateway data was just deleted
  # (EvolutionApi#delete_instance): its chat list, groups, contacts, labels,
  # names and the webhook mark. Every such key has the instance as a whole
  # path segment ("whatsapp-chat-list/<instance>", "whatsapp-lid/<instance>/…"),
  # so "mocpos-x" never matches "mocpos-x-ab12cd".
  def forget(instance)
    return if instance.blank?

    store.delete_matched(%r{/#{Regexp.escape(instance.to_s)}(?:/|\z)})
  rescue StandardError => e
    Rails.logger.warn("[WhatsappCache] #{instance} not forgotten: #{e.class}: #{e.message}")
  end
end
