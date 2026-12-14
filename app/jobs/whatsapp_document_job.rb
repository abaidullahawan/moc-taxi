# frozen_string_literal: true

# Posts a finished PDF to the party's WhatsApp through Evolution API — the last
# step of "Send PDF on WhatsApp" (see WhatsappDelivery). Queued by
# PdfExportJob once the document's PDF is written.
#
# On the `pdf` queue because the user is watching a "Sending…" toast, and
# without the tenant lock: everything it needs was fixed in the delivery when
# it was created, so it touches no tenant database (only the central
# whatsapp_messages copy of what it sent).
class WhatsappDocumentJob < ApplicationJob
  queue_as :pdf
  self.tenant_lock = false

  # Not retried: a timeout can come back after WhatsApp already delivered the
  # file, and a retry would send it twice. The page reports the failure and
  # the user can send again.
  sidekiq_options retry: false if respond_to?(:sidekiq_options)

  def perform(delivery_id, pdf_path)
    delivery = WhatsappDelivery.find(delivery_id)
    return if delivery.nil? || %w[sent failed].include?(delivery['state'])

    WhatsappDelivery.update(delivery_id, 'state' => 'sending')
    # Evolution, or the Cloud API for an official number (which only reaches
    # someone who messaged in the last 24 hours; Meta's refusal is reported).
    number = WhatsappNumber.find_by(instance: delivery['instance'])
    gateway = number ? number.gateway : EvolutionApi.new(delivery['instance'])
    message = gateway.send_document(
      number: delivery['phone'], pdf: File.binread(pdf_path),
      file_name: delivery['file_name'], caption: delivery['caption']
    )
    WhatsappDelivery.update(delivery_id, 'state' => 'sent', 'sent_at' => Time.current.iso8601)
    keep(delivery, message)
  rescue StandardError => e
    Rails.logger.error("[WhatsappDocumentJob] #{delivery_id}: #{e.class}: #{e.message}")
    WhatsappDelivery.fail!(delivery_id, e.is_a?(EvolutionApi::Error) ? e.message : 'The PDF could not be sent on WhatsApp.')
  end

  private

  # The sent PDF into the app's copy of the chat (WhatsappMessage, central
  # database), with who sent it. After the delivery is marked sent, and never
  # failing it: the PDF is already on the customer's phone.
  def keep(delivery, message)
    number = WhatsappNumber.find_by(instance: delivery['instance'])
    WhatsappMessage.store(number, message, phone: WhatsappShare.normalize_phone(delivery['phone']),
                                           sent_by: delivery['user_id'])
  rescue StandardError => e
    Rails.logger.warn("[WhatsappDocumentJob] message not saved: #{e.class}: #{e.message}")
  end
end
