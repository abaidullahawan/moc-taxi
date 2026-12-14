# frozen_string_literal: true

# The incoming-call ringer on every page (layouts/shared/_whatsapp_call_ringer):
# which official WhatsApp numbers ring for the signed-in user.
#
# Only users who may take any call (WhatsappChatsController.allowed?: super
# admin, developer), in a company with the Cloud API pilot on and at least
# one official number. Everyone else hears calls in the chat box on their
# leads, as before.
#
# Read on every page, so cached per company; WhatsappNumber and
# WhatsappSetting clear it when they change (.forget).
module WhatsappCallRingerHelper
  CACHE_TTL = 10.minutes

  def self.cache_key(company)
    "whatsapp-call-ringer/#{company}"
  end

  def self.forget(company)
    Rails.cache.delete(cache_key(company))
  end

  # [{ id:, label:, instance: }] of the company's official numbers, or [].
  def whatsapp_call_ringer_numbers
    return [] unless user_signed_in? && WhatsappChatsController.allowed?(current_user)

    company = Thread.current[:ar_connection_key].to_s.presence || Rails.env
    Rails.cache.fetch(WhatsappCallRingerHelper.cache_key(company), expires_in: CACHE_TTL) do
      next [] unless WhatsappSetting.cloud_api?(company)

      WhatsappNumber.for_company_key(company).where(provider: 'cloud').order(:id)
                    .map { |n| { id: n.id, label: n.label, instance: n.instance } }
    end
  rescue ActiveRecord::ActiveRecordError => e
    # A page must never fail over the ringer (e.g. a database not migrated yet).
    Rails.logger.warn("[WhatsappCallRinger] #{e.class}: #{e.message}")
    []
  end
end
