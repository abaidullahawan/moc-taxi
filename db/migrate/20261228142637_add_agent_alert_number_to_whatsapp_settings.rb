# frozen_string_literal: true

# "Tell agents about new leads" on Settings → WhatsApp (LeadAgentAlertJob).
#
#   whatsapp_settings.agent_alert_number_id  the company number
#                                            (whatsapp_numbers.id) that messages
#                                            an agent when a lead is given to
#                                            them; nil = off, the default
#
# Central database, like the table. Guarded, so running it against a tenant
# by mistake, or twice, is harmless.
class AddAgentAlertNumberToWhatsappSettings < ActiveRecord::Migration[7.1]
  def up
    return unless table_exists?(:whatsapp_settings)
    return if column_exists?(:whatsapp_settings, :agent_alert_number_id)

    add_column :whatsapp_settings, :agent_alert_number_id, :bigint
  end

  def down
    remove_column :whatsapp_settings, :agent_alert_number_id, if_exists: true if table_exists?(:whatsapp_settings)
  end
end
