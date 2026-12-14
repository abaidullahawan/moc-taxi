# frozen_string_literal: true

# Sends the company's WhatsApp welcome message in reply to a chat's first
# message (queued by WhatsappWelcome from the webhook). Nothing is sent when
# the company has turned the welcome off since, or the chat turns out to have
# earlier messages after all (WhatsappWelcome.first_contact?).
#
# On the `pdf` queue and without the tenant lock, like WhatsappDocumentJob:
# it touches no tenant database (only the central settings and messages),
# and a welcome should arrive while the customer is still looking.
class WhatsappWelcomeJob < ApplicationJob
  queue_as :pdf
  self.tenant_lock = false

  # Not retried: a timeout can come back after WhatsApp already delivered the
  # text, and a retry would welcome them twice.
  sidekiq_options retry: false if respond_to?(:sidekiq_options)

  def perform(instance, jid, message_id, ts)
    number = WhatsappNumber.find_by(instance: instance)
    setting = number && WhatsappSetting.find_by(company: number.company)
    return unless setting&.welcome?

    gateway = number.gateway # Evolution, or the Cloud API for an official number
    return unless WhatsappWelcome.first_contact?(number, jid, message_id, ts.to_i, gateway: gateway)

    sent = gateway.send_text(number: jid, text: setting.welcome_message.strip)
    keep(number, sent, jid)
    Rails.logger.info("[WhatsappWelcomeJob] #{instance}: welcome sent")
  rescue EvolutionApi::Error => e
    Rails.logger.warn("[WhatsappWelcomeJob] #{instance}: not sent: #{e.message}")
  end

  private

  # The welcome into the app's copy of the chat, so the dock and lead card
  # show it, and so the chat is no longer a first contact. Never fails the
  # job: the text is already on the customer's phone.
  def keep(number, sent, jid)
    WhatsappMessage.store(number, sent, phone: WhatsappInbox.phone_of(jid))
  rescue StandardError => e
    Rails.logger.warn("[WhatsappWelcomeJob] #{number.instance}: not saved: #{e.class}: #{e.message}")
  end
end
