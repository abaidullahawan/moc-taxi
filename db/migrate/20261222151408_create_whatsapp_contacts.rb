# frozen_string_literal: true

# Contacts saved from the WhatsApp chat dock ("Save contact", WhatsappContact):
# the name a company gives a WhatsApp number, shown for that number in every
# chat list, group and mention, and, when asked, also saved in the linked
# phone's address book (WhatsappPhoneContacts; on_phones records where).
#
# Central database, next to whatsapp_messages, keyed by the tenant's
# connection key (`company`). One row per company and phone; `tail` is the
# phone's last 10 digits, how the dock matches CRM numbers. utf8mb4: names
# carry emoji and Urdu. Guarded, so running it against a tenant by mistake,
# or twice, is harmless.
class CreateWhatsappContacts < ActiveRecord::Migration[7.1]
  def up
    return if table_exists?(:whatsapp_contacts)

    create_table :whatsapp_contacts, charset: 'utf8mb4', collation: 'utf8mb4_unicode_ci' do |t|
      t.string :company, null: false
      t.string :phone, limit: 20, null: false
      t.string :tail, limit: 10, null: false
      t.string :name, limit: 100, null: false
      t.json :on_phones
      t.string :phone_error
      t.integer :saved_by_user_id
      t.timestamps
    end
    add_index :whatsapp_contacts, %i[company phone], unique: true
    add_index :whatsapp_contacts, %i[company tail]
  end

  def down
    drop_table :whatsapp_contacts, if_exists: true
  end
end
