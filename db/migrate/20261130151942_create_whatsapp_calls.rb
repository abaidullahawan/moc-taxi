# frozen_string_literal: true

# WhatsApp voice calls on an official number (WhatsApp Cloud API calling,
# WhatsappCall): one row per call, in or out, from Meta's first webhook (or
# the agent's Call button) to its end.
#
# Central database, like whatsapp_messages: the webhook writes it without
# switching tenant. Guarded, so running it against a tenant by mistake, or
# twice, is harmless.
class CreateWhatsappCalls < ActiveRecord::Migration[7.1]
  def up
    return if table_exists?(:whatsapp_calls)

    create_table :whatsapp_calls, charset: 'utf8mb4', collation: 'utf8mb4_unicode_ci' do |t|
      t.string :company, null: false
      t.integer :whatsapp_number_id
      t.string :instance, null: false
      t.string :call_id, limit: 128, null: false
      t.string :direction, limit: 10, null: false
      t.string :phone, limit: 20
      t.string :push_name
      t.string :status, limit: 12, null: false, default: 'ringing'
      t.text :offer_sdp
      t.integer :started_by_user_id
      t.integer :answered_by_user_id
      t.datetime :answered_at
      t.datetime :ended_at
      t.integer :duration
      t.string :error
      t.timestamps
    end
    add_index :whatsapp_calls, :call_id, unique: true
    add_index :whatsapp_calls, %i[instance status]
    add_index :whatsapp_calls, %i[company phone created_at]
  end

  def down
    drop_table :whatsapp_calls, if_exists: true
  end
end
