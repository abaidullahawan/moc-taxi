# frozen_string_literal: true

# WhatsApp's official Cloud API (Meta), next to the Evolution gateway.
#
#   whatsapp_numbers.provider        'evolution' (QR-linked, every existing row)
#                                    or 'cloud' (an official number, WhatsappCloudApi)
#   whatsapp_numbers.phone_number_id Meta's id for a cloud number; the webhook
#                                    finds the number by it
#   whatsapp_numbers.waba_id         its WhatsApp Business Account
#   whatsapp_numbers.access_token_ciphertext
#                                    the token it sends with, encrypted (MetaSecret)
#   whatsapp_messages.media_ref      a cloud message's media id, for downloading
#                                    the photo / document later
#   whatsapp_settings.cloud_api_enabled
#                                    the pilot switch: off for every company until
#                                    a developer turns it on
#
# Central database, like the tables it changes. Guarded, so running it
# against a tenant by mistake, or twice, is harmless.
class AddCloudApiToWhatsapp < ActiveRecord::Migration[7.1]
  def up
    if table_exists?(:whatsapp_numbers)
      add_column :whatsapp_numbers, :provider, :string, limit: 10, null: false, default: 'evolution' unless column_exists?(:whatsapp_numbers, :provider)
      add_column :whatsapp_numbers, :phone_number_id, :string, limit: 32 unless column_exists?(:whatsapp_numbers, :phone_number_id)
      add_column :whatsapp_numbers, :waba_id, :string, limit: 32 unless column_exists?(:whatsapp_numbers, :waba_id)
      add_column :whatsapp_numbers, :access_token_ciphertext, :text unless column_exists?(:whatsapp_numbers, :access_token_ciphertext)
      add_index :whatsapp_numbers, :phone_number_id, unique: true unless index_exists?(:whatsapp_numbers, :phone_number_id)
    end

    if table_exists?(:whatsapp_messages) && !column_exists?(:whatsapp_messages, :media_ref)
      add_column :whatsapp_messages, :media_ref, :string, limit: 64
    end

    return unless table_exists?(:whatsapp_settings)
    return if column_exists?(:whatsapp_settings, :cloud_api_enabled)

    add_column :whatsapp_settings, :cloud_api_enabled, :boolean, null: false, default: false
  end

  def down
    remove_column :whatsapp_settings, :cloud_api_enabled, if_exists: true if table_exists?(:whatsapp_settings)
    remove_column :whatsapp_messages, :media_ref, if_exists: true if table_exists?(:whatsapp_messages)
    return unless table_exists?(:whatsapp_numbers)

    remove_index :whatsapp_numbers, :phone_number_id, if_exists: true
    %i[access_token_ciphertext waba_id phone_number_id provider].each do |column|
      remove_column :whatsapp_numbers, column, if_exists: true
    end
  end
end
