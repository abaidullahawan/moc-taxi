# frozen_string_literal: true

# A company's own WhatsApp stickers (WhatsappSticker), sent from the chat
# dock's sticker tab.
#
# Central database, like whatsapp_templates, keyed by the tenant's connection
# key (`company`); the picture is in the row (MEDIUMBLOB; the app keeps it to
# WhatsappSticker::MAX_BYTES), so every app server can read it. Guarded, so
# running it against a tenant by mistake, or twice, is harmless.
class CreateWhatsappStickers < ActiveRecord::Migration[7.1]
  def up
    return if table_exists?(:whatsapp_stickers)

    create_table :whatsapp_stickers, charset: 'utf8mb4', collation: 'utf8mb4_unicode_ci' do |t|
      t.string :company, null: false
      t.string :sha256, limit: 64, null: false
      t.string :content_type, limit: 40, null: false
      t.integer :byte_size, null: false
      t.binary :data, limit: 16.megabytes - 1, null: false
      t.integer :created_by_id
      t.timestamps
    end
    add_index :whatsapp_stickers, %i[company sha256], unique: true, name: 'index_whatsapp_stickers_on_company_and_sha256'
  end

  def down
    drop_table :whatsapp_stickers, if_exists: true
  end
end
