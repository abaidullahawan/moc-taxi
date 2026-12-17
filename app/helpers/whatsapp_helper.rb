# frozen_string_literal: true

module WhatsappHelper
  # Whatsapp dock "Create lead" bar; never raises when central tables are missing.
  def whatsapp_leads_on?
    company = Thread.current[:ar_connection_key].to_s.presence || Rails.env.to_s
    WhatsappSetting.leads_on_for?(company)
  end
end