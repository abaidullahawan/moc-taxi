# frozen_string_literal: true

# Saves one message's file to the media store (WhatsappMediaFile.keep!), queued
# by WhatsappMediaFile.keep_later when someone opens or sends a file in the
# chat dock. spool: the bytes the request already had, in a file under
# tmp/whatsapp_media_spool (deleted here, whatever happens); without it, or
# when the spool is not on this machine, the file is fetched from WhatsApp
# again.
#
# Without the tenant lock: central whatsapp_* tables, the gateway and the
# store only. Not retried: the next open queues it again.
class WhatsappMediaSaveJob < ApplicationJob
  queue_as :default
  self.tenant_lock = false
  sidekiq_options retry: false if respond_to?(:sidekiq_options)

  def perform(number_id, message_id, spool = nil, meta = {})
    number = WhatsappNumber.find_by(id: number_id)
    return unless number && WhatsappMediaStore.enabled?

    meta = meta.to_h.stringify_keys
    data = File.binread(spool) if WhatsappMediaFile.spooled?(spool) && File.file?(spool)
    if data.nil?
      media = number.gateway.media(message_id)
      data = Base64.decode64(media['base64'].to_s)
      meta['mime'] ||= media['mimetype']
      meta['name'] ||= media['fileName']
    end
    return if data.empty?

    WhatsappMediaFile.keep!(number, message_id, data,
                            mime: meta['mime'], name: meta['name'], kind: meta['kind'], chat_jid: meta['chat_jid'],
                            message_at: (Time.zone.parse(meta['message_at']) if meta['message_at'].present?))
  rescue EvolutionApi::Error, WhatsappMediaStore::Error => e
    Rails.logger.info("[WhatsappMediaSave] #{message_id}: #{e.message.first(300)}")
  ensure
    FileUtils.rm_f(spool) if WhatsappMediaFile.spooled?(spool)
  end
end
