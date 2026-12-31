# frozen_string_literal: true

# The WhatsApp dock's Status and Calls tabs.
#
#   whatsapp_numbers.show_statuses  "Show statuses" for a QR-linked number, off
#                                   by default (WhatsappStatus)
#   whatsapp_statuses               contacts' statuses of the last 24 hours
#   whatsapp_calls.video            a video call
#   whatsapp_calls.remote_jid       the other side when no phone is known: a
#                                   private LID, or a group
#
# whatsapp_calls is unique per number and call now, not per call: a call from
# one linked number to another is a call on both (WhatsappPhoneCalls).
#
# Central database, like all of these. Guarded, so running it against a tenant
# by mistake, or twice, is harmless.
class AddWhatsappStatusesAndPhoneCalls < ActiveRecord::Migration[7.1]
  OLD_INDEX = 'index_whatsapp_calls_on_call_id'
  NEW_INDEX = 'index_whatsapp_calls_on_instance_and_call_id'
  LIST_INDEX = 'index_whatsapp_calls_on_instance_and_created_at'

  def up
    if table_exists?(:whatsapp_numbers) && !column_exists?(:whatsapp_numbers, :show_statuses)
      add_column :whatsapp_numbers, :show_statuses, :boolean, default: false, null: false
    end
    change_calls if table_exists?(:whatsapp_calls)
    return if table_exists?(:whatsapp_statuses)

    create_table :whatsapp_statuses, charset: 'utf8mb4', collation: 'utf8mb4_unicode_ci' do |t|
      t.string :company, null: false
      t.integer :whatsapp_number_id
      t.string :instance, null: false
      t.string :message_id, limit: 100, null: false
      t.string :author_jid, limit: 80
      t.string :phone, limit: 20
      t.string :push_name
      t.boolean :from_me, default: false, null: false
      t.string :kind, limit: 10, null: false
      t.text :body
      t.string :background, limit: 7
      t.text :thumb, limit: 16.megabytes - 1
      t.datetime :posted_at, null: false
      t.timestamps
    end
    add_index :whatsapp_statuses, %i[instance message_id], unique: true, name: 'index_whatsapp_statuses_on_instance_and_message_id'
    add_index :whatsapp_statuses, %i[instance posted_at], name: 'index_whatsapp_statuses_on_instance_and_posted_at'
  end

  # The calls' new columns and index stay: rows made since may need them.
  def down
    drop_table :whatsapp_statuses, if_exists: true
    remove_column :whatsapp_numbers, :show_statuses, if_exists: true if table_exists?(:whatsapp_numbers)
  end

  private

  def change_calls
    add_column :whatsapp_calls, :video, :boolean, default: false, null: false unless column_exists?(:whatsapp_calls, :video)
    add_column :whatsapp_calls, :remote_jid, :string, limit: 80 unless column_exists?(:whatsapp_calls, :remote_jid)
    unless index_name_exists?(:whatsapp_calls, NEW_INDEX)
      add_index :whatsapp_calls, %i[instance call_id], unique: true, name: NEW_INDEX
    end
    unless index_name_exists?(:whatsapp_calls, LIST_INDEX)
      add_index :whatsapp_calls, %i[instance created_at], name: LIST_INDEX
    end
    old = connection.indexes(:whatsapp_calls).find { |i| i.name == OLD_INDEX }
    return unless old&.unique

    remove_index :whatsapp_calls, name: OLD_INDEX
    add_index :whatsapp_calls, :call_id, name: OLD_INDEX
  end
end
