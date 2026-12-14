# Per-company WhatsApp settings (WhatsappSetting), for now whether a number
# that is not in the CRM becomes a lead: off, from the chat's "Create lead"
# button only, or automatically on its first message (and the button).
#
# Central database, next to whatsapp_numbers: the webhook that sees a new
# number's message never switches tenant, so it must be able to read the
# setting from here. Each row carries the tenant's connection key (`company`).
# Guarded, so running it against a tenant by mistake, or twice, is harmless.
class CreateWhatsappSettings < ActiveRecord::Migration[7.1]
  def up
    return if table_exists?(:whatsapp_settings)

    create_table :whatsapp_settings, charset: 'utf8mb4', collation: 'utf8mb4_unicode_ci' do |t|
      t.string :company, null: false
      t.string :lead_mode, limit: 10, null: false, default: 'off'
      t.integer :lead_source_id
      t.integer :updated_by_id
      t.timestamps
    end
    add_index :whatsapp_settings, :company, unique: true
  end

  def down
    drop_table :whatsapp_settings, if_exists: true
  end
end
