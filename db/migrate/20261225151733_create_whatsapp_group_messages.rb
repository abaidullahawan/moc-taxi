# frozen_string_literal: true

# What was written in WhatsApp groups, for the chat dock's search
# (WhatsappGroupMessage). whatsapp_messages holds one-to-one chats only.
#
# Central database, next to whatsapp_messages, keyed by the tenant's
# connection key (`company`). utf8mb4: messages carry emoji and Urdu.
# Guarded, so running it against a tenant by mistake, or twice, is harmless.
class CreateWhatsappGroupMessages < ActiveRecord::Migration[7.1]
  def up
    return if table_exists?(:whatsapp_group_messages)

    create_table :whatsapp_group_messages, charset: 'utf8mb4', collation: 'utf8mb4_unicode_ci' do |t|
      t.string :company, null: false
      t.string :instance, null: false
      t.string :message_id, limit: 100, null: false
      t.string :remote_jid, limit: 80, null: false
      t.string :sender_jid, limit: 80
      t.string :push_name
      t.boolean :from_me, default: false, null: false
      t.text :body, null: false
      t.datetime :sent_at, null: false
      t.timestamps
    end
    add_index :whatsapp_group_messages, %i[instance message_id], unique: true
    add_index :whatsapp_group_messages, %i[instance remote_jid sent_at], name: 'index_whatsapp_group_messages_on_instance_jid_sent_at'
  end

  def down
    drop_table :whatsapp_group_messages, if_exists: true
  end
end
