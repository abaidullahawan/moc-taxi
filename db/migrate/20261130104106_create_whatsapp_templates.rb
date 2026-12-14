# frozen_string_literal: true

# Saved WhatsApp replies (WhatsappTemplate): ready-made messages a company
# keeps on Settings → WhatsApp, picked from the chat dock's composer.
#
# Central database, next to whatsapp_settings and whatsapp_numbers, so one
# migration covers every company; each row carries the tenant's connection key
# (`company`). utf8mb4, since templates are where emoji live. Guarded, so
# running it against a tenant by mistake, or twice, is harmless.
class CreateWhatsappTemplates < ActiveRecord::Migration[7.1]
  def up
    return if table_exists?(:whatsapp_templates)

    create_table :whatsapp_templates, charset: 'utf8mb4', collation: 'utf8mb4_unicode_ci' do |t|
      t.string :company, null: false
      t.string :title, limit: 60, null: false
      t.text :body, null: false
      t.integer :created_by_id
      t.integer :updated_by_id
      t.timestamps
    end
    add_index :whatsapp_templates, %i[company title], unique: true
  end

  def down
    drop_table :whatsapp_templates, if_exists: true
  end
end
