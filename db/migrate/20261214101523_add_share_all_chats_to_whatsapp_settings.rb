# frozen_string_literal: true

# "Everyone sees every chat" on Settings → WhatsApp
# (WhatsappSetting#share_all_chats): every member of the company gets the
# whole inbox of every number, as super admins do
# (WhatsappChatsController.allowed?). Off by default, so nothing changes
# until a company turns it on.
#
# Central database, like whatsapp_settings itself. Guarded, so running it
# against a tenant by mistake, or twice, is harmless.
class AddShareAllChatsToWhatsappSettings < ActiveRecord::Migration[7.1]
  def up
    return unless table_exists?(:whatsapp_settings)
    return if column_exists?(:whatsapp_settings, :share_all_chats)

    add_column :whatsapp_settings, :share_all_chats, :boolean, null: false, default: false
  end

  def down
    remove_column :whatsapp_settings, :share_all_chats, if_exists: true if table_exists?(:whatsapp_settings)
  end
end
