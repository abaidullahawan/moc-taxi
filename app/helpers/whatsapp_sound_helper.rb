# frozen_string_literal: true

# Which WhatsApp numbers' new messages sound for the signed-in user on every
# page (whatsapp_chats/_sound): all of the company's for those who see every
# chat (WhatsappChatsController.allowed?), else the one they are assigned to.
# Nil for everyone else (their leads' chats sound in the leads page's dock),
# and where live updates are not set up.
module WhatsappSoundHelper
  def whatsapp_sound_feed
    return unless user_signed_in? && WhatsappLive.enabled?

    instances =
      if WhatsappChatsController.allowed?(current_user)
        company = Thread.current[:ar_connection_key].to_s.presence || Rails.env
        WhatsappNumber.for_company_key(company).order(:id).pluck(:instance)
      else
        [WhatsappChatsController.own_number(current_user)&.instance].compact
      end
    return if instances.empty?

    { cable: ActionCable.server.config.mount_path || '/cable', ticket: WhatsappLive.ticket_for_instances(instances),
      renew: whatsapp_chat_live_path(wa_number: 'all') }
  rescue ActiveRecord::ActiveRecordError => e
    # A page must never fail over its sound (e.g. a database not migrated yet).
    Rails.logger.warn("[WhatsappSound] #{e.class}: #{e.message}")
    nil
  end
end
