# The app's own copy of WhatsApp messages (WhatsappMessage), so a lead's chat
# history survives the gateway: Evolution's store can be off, wiped, or lose a
# number's history when the phone is linked again.
#
# Central database, next to whatsapp_numbers: rows arrive on the webhook
# (WhatsappEventsEndpoint), which must never switch tenant databases. Each row
# carries the tenant's connection key (`company`). Guarded, so running it
# against a tenant by mistake, or twice, is harmless.
class CreateWhatsappMessages < ActiveRecord::Migration[7.1]
  def up
    return if table_exists?(:whatsapp_messages)

    create_table :whatsapp_messages, charset: 'utf8mb4', collation: 'utf8mb4_unicode_ci' do |t|
      t.string :company, null: false
      t.integer :whatsapp_number_id
      t.string :instance, null: false
      t.string :message_id, limit: 100, null: false
      t.string :remote_jid, limit: 80
      t.string :phone, limit: 20
      t.boolean :from_me, null: false, default: false
      t.string :push_name
      t.string :kind, limit: 20
      t.boolean :media, null: false, default: false
      t.text :body
      t.string :file_name
      t.text :thumb, size: :medium
      t.string :status, limit: 12
      t.integer :sent_by_user_id
      t.datetime :sent_at, null: false
      t.timestamps
    end
    add_index :whatsapp_messages, %i[instance message_id], unique: true
    add_index :whatsapp_messages, %i[company phone sent_at]
  end

  def down
    drop_table :whatsapp_messages, if_exists: true
  end
end
