# frozen_string_literal: true

# Saved WhatsApp media (WhatsappMediaFile): the photos, voice notes, videos
# and documents of a company's chats, copied to the media store (Cloudflare
# R2, WhatsappMediaStore) when someone opens or sends one in the CRM, and by
# "Save older media" on Settings → WhatsApp (WhatsappMediaBackfillJob). One
# row per message; the file itself is stored once per content (sha256), so a
# PDF sent to fifty chats takes the space of one.
#
# whatsapp_numbers.media_backfill: that number's "Save older media" run
# (WhatsappMediaBackfill), progress included.
#
# Central database, next to whatsapp_messages and whatsapp_numbers. utf8mb4:
# file names carry emoji. Guarded, so running it against a tenant by mistake,
# or twice, is harmless.
class CreateWhatsappMediaFiles < ActiveRecord::Migration[7.1]
  def up
    unless table_exists?(:whatsapp_media_files)
      create_table :whatsapp_media_files, charset: 'utf8mb4', collation: 'utf8mb4_unicode_ci' do |t|
        t.string :company, null: false
        t.integer :whatsapp_number_id
        t.string :instance, null: false
        t.string :message_id, limit: 100, null: false
        t.string :chat_jid, limit: 80
        t.string :kind, limit: 10, null: false
        t.string :status, limit: 10, null: false
        t.string :content_type, limit: 100
        t.string :file_name
        t.string :sha256, limit: 64
        t.bigint :byte_size
        t.bigint :original_size
        t.integer :attempts, null: false, default: 0
        t.string :error
        t.datetime :message_at
        t.datetime :expires_at
        t.timestamps
      end
      add_index :whatsapp_media_files, %i[instance message_id], unique: true
      add_index :whatsapp_media_files, :sha256
      add_index :whatsapp_media_files, :expires_at
      add_index :whatsapp_media_files, %i[company status kind]
    end

    return unless table_exists?(:whatsapp_numbers)
    return if column_exists?(:whatsapp_numbers, :media_backfill)

    add_column :whatsapp_numbers, :media_backfill, :json
  end

  def down
    drop_table :whatsapp_media_files, if_exists: true
    remove_column :whatsapp_numbers, :media_backfill, if_exists: true if table_exists?(:whatsapp_numbers)
  end
end
