# frozen_string_literal: true

# Messages written now in the WhatsApp chat dock to go out later
# (WhatsappScheduledMessage, sent by WhatsappScheduledMessagesJob).
#
# Central database, next to whatsapp_messages, keyed by the tenant's
# connection key (`company`): the job that sends them and the webhook that
# cancels them never touch a tenant database. utf8mb4: messages carry emoji
# and Urdu. Guarded, so running it against a tenant by mistake, or twice, is
# harmless.
class CreateWhatsappScheduledMessages < ActiveRecord::Migration[7.1]
  def up
    return if table_exists?(:whatsapp_scheduled_messages)

    create_table :whatsapp_scheduled_messages, charset: 'utf8mb4', collation: 'utf8mb4_unicode_ci' do |t|
      t.string :company, null: false
      t.integer :whatsapp_number_id, null: false
      t.string :instance, null: false
      t.string :jid, limit: 80, null: false
      t.string :phone, limit: 20
      t.string :chat_name, limit: 100
      t.text :body, null: false
      t.datetime :send_at, null: false
      t.boolean :cancel_on_reply, null: false, default: true
      t.string :status, limit: 12, null: false, default: 'scheduled'
      t.string :error
      t.string :message_id, limit: 100
      t.datetime :claimed_at
      t.datetime :sent_at
      t.datetime :dismissed_at
      t.integer :created_by_id
      t.integer :cancelled_by_id
      t.timestamps
    end
    add_index :whatsapp_scheduled_messages, %i[status send_at], name: 'index_whatsapp_scheduled_on_status_and_send_at'
    add_index :whatsapp_scheduled_messages, %i[instance status], name: 'index_whatsapp_scheduled_on_instance_and_status'
    add_index :whatsapp_scheduled_messages, %i[company status], name: 'index_whatsapp_scheduled_on_company_and_status'
  end

  def down
    drop_table :whatsapp_scheduled_messages, if_exists: true
  end
end
