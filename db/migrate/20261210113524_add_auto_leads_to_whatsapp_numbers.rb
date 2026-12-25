# frozen_string_literal: true

# Per-number automatic leads, and the index behind Settings → WhatsApp's
# "Team activity" card.
#
#   whatsapp_numbers.auto_leads  with the company's lead mode on "Automatically"
#                                (WhatsappSetting#auto_leads?), a new number's
#                                first message to THIS number makes a lead
#                                (WhatsappAutoLead). True for every existing
#                                number, so nothing changes until someone
#                                unticks one.
#   whatsapp_messages (company, from_me, sent_at)
#                                what each team member sent lately
#                                (WhatsappActivity), without reading every
#                                message the company ever had.
#
# Central database, like whatsapp_numbers. Guarded, so running it against a
# tenant by mistake, or twice, is harmless.
class AddAutoLeadsToWhatsappNumbers < ActiveRecord::Migration[7.1]
  INDEX = 'index_whatsapp_messages_on_company_from_me_sent_at'

  def up
    if table_exists?(:whatsapp_numbers) && !column_exists?(:whatsapp_numbers, :auto_leads)
      add_column :whatsapp_numbers, :auto_leads, :boolean, default: true, null: false
    end
    return unless table_exists?(:whatsapp_messages) && !index_exists?(:whatsapp_messages, nil, name: INDEX)

    add_index :whatsapp_messages, %i[company from_me sent_at], name: INDEX
  end

  def down
    remove_index :whatsapp_messages, name: INDEX if table_exists?(:whatsapp_messages) && index_exists?(:whatsapp_messages, nil, name: INDEX)
    remove_column :whatsapp_numbers, :auto_leads, if_exists: true if table_exists?(:whatsapp_numbers)
  end
end
