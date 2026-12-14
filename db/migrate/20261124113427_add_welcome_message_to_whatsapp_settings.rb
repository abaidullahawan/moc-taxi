# frozen_string_literal: true

# The WhatsApp welcome message (WhatsappSetting#welcome?): text a company
# writes on Settings → WhatsApp, sent automatically in reply to someone's
# first message to one of its numbers (WhatsappWelcome).
#
# Also an index for "has this chat had any message before?", which the
# welcome asks by instance and chat address (a private LID has no phone).
#
# Central database, like whatsapp_settings and whatsapp_messages. Guarded, so
# running it against a tenant by mistake, or twice, is harmless.
class AddWelcomeMessageToWhatsappSettings < ActiveRecord::Migration[7.1]
  def up
    if table_exists?(:whatsapp_settings)
      add_column :whatsapp_settings, :welcome_enabled, :boolean, null: false, default: false unless column_exists?(:whatsapp_settings, :welcome_enabled)
      add_column :whatsapp_settings, :welcome_message, :text unless column_exists?(:whatsapp_settings, :welcome_message)
    end

    return unless table_exists?(:whatsapp_messages)
    return if index_exists?(:whatsapp_messages, %i[instance remote_jid sent_at])

    add_index :whatsapp_messages, %i[instance remote_jid sent_at]
  end

  def down
    remove_index :whatsapp_messages, %i[instance remote_jid sent_at], if_exists: true if table_exists?(:whatsapp_messages)
    return unless table_exists?(:whatsapp_settings)

    remove_column :whatsapp_settings, :welcome_message, if_exists: true
    remove_column :whatsapp_settings, :welcome_enabled, if_exists: true
  end
end
