# frozen_string_literal: true

# Voice calls on QR-linked numbers (WaVoice): whether the number's calling
# link, a second linked device held by the wa_voice service, is set up.
#
#   voice_linked_at  when it was linked; nil = calls off for this number
#   voice_phone      the phone that scanned it (should be the number's own)
#
# Central database, like whatsapp_numbers. Guarded, so running it against a
# tenant by mistake, or twice, is harmless.
class AddVoiceLinkToWhatsappNumbers < ActiveRecord::Migration[7.1]
  def up
    return unless table_exists?(:whatsapp_numbers)

    add_column :whatsapp_numbers, :voice_linked_at, :datetime unless column_exists?(:whatsapp_numbers, :voice_linked_at)
    add_column :whatsapp_numbers, :voice_phone, :string, limit: 20 unless column_exists?(:whatsapp_numbers, :voice_phone)
  end

  def down
    return unless table_exists?(:whatsapp_numbers)

    remove_column :whatsapp_numbers, :voice_phone, if_exists: true
    remove_column :whatsapp_numbers, :voice_linked_at, if_exists: true
  end
end
