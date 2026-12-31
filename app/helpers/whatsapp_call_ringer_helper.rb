# frozen_string_literal: true

# The incoming-call ringer on every page (layouts/shared/_whatsapp_call_ringer):
# which WhatsApp numbers ring for the signed-in user: official numbers in a
# company with the Cloud API pilot on, and QR-linked numbers with calls on
# (WhatsappNumber#voice?, WaVoice; engine 'voice', whose calls only the ringer
# carries, also on pages with the chat box, and which it also places: dial).
#
# Super admins, admins and developers (WhatsappChatsController.allowed?), and
# everyone when Settings → WhatsApp has "Everyone sees every chat" on, hear
# every such number; a user assigned to one hears that one. Everyone else
# hears official numbers' calls in the chat box on their leads, as before.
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

  # [{ id:, label:, instance:, engine: 'cloud'|'voice' }] of the company's
  # numbers that take calls, or [].
  def whatsapp_call_ringer_numbers
    return [] unless user_signed_in?

    everyone = WhatsappChatsController.allowed?(current_user)
    own = WhatsappChatsController.own_number(current_user) unless everyone
    return [] unless everyone || own&.calls?

    company = Thread.current[:ar_connection_key].to_s.presence || Rails.env
    numbers = Rails.cache.fetch(WhatsappCallRingerHelper.cache_key(company), expires_in: CACHE_TTL) do
      cloud = WhatsappSetting.cloud_api?(company)
      WhatsappNumber.for_company_key(company).order(:id).to_a
                    .select { |n| n.cloud? ? cloud : n.voice? }
                    .map { |n| { id: n.id, label: n.label, instance: n.instance, engine: n.cloud? ? 'cloud' : 'voice' } }
    end
    everyone ? numbers : numbers.select { |n| n[:id] == own.id }
  rescue ActiveRecord::ActiveRecordError => e
    # A page must never fail over the ringer (e.g. a database not migrated yet).
    Rails.logger.warn("[WhatsappCallRinger] #{e.class}: #{e.message}")
    []
  end
end
