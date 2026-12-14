# Several WhatsApp numbers per company (WhatsappNumber). Until now a company
# had exactly one, its Evolution instance named after the tenant
# (EvolutionApi.instance_name), with nothing stored in the app.
#
# Central database, next to users and lead_flows: numbers are assigned to
# users, and users is central. Each row carries the tenant's connection key
# (`company`). A company's existing number needs no data migration: the first
# read (WhatsappNumber.for_company) files it as the default under its old
# instance name, so it stays linked. Guarded, so running it against a tenant by
# mistake, or twice, is harmless.
class CreateWhatsappNumbers < ActiveRecord::Migration[7.1]
  def up
    return if table_exists?(:whatsapp_numbers)

    create_table :whatsapp_numbers, charset: 'utf8mb4', collation: 'utf8mb4_unicode_ci' do |t|
      t.string :company, null: false
      t.string :label, limit: 60, null: false
      t.string :instance, null: false
      t.boolean :is_default, null: false, default: false
      t.json :user_ids
      t.string :phone, limit: 20
      t.string :profile_name
      t.integer :created_by_id
      t.timestamps
    end
    add_index :whatsapp_numbers, :instance, unique: true
    add_index :whatsapp_numbers, :company
  end

  def down
    drop_table :whatsapp_numbers, if_exists: true
  end
end
