# frozen_string_literal: true

# Call recording for WhatsApp calls carried by wa_voice (WaVoice).
#
#   whatsapp_settings.call_recording  the company's "Record calls" switch on
#                                     Settings → WhatsApp; off by default, and
#                                     calls are recorded only while it is on
#   whatsapp_calls.recording_format   m4a or wav once wa_voice has the file
#                                     (its "recorded" event); nil = none
#   whatsapp_calls.recording_size     the file's bytes
#
# The files stay on the wa_voice server; the CRM plays them through
# WhatsappChatsController#call_recording.
#
# Central database, like both tables. Guarded, so running it against a tenant
# by mistake, or twice, is harmless.
class AddCallRecording < ActiveRecord::Migration[7.1]
  def up
    if table_exists?(:whatsapp_settings) && !column_exists?(:whatsapp_settings, :call_recording)
      add_column :whatsapp_settings, :call_recording, :boolean, default: false, null: false
    end
    return unless table_exists?(:whatsapp_calls)

    add_column :whatsapp_calls, :recording_format, :string, limit: 4 unless column_exists?(:whatsapp_calls, :recording_format)
    add_column :whatsapp_calls, :recording_size, :bigint unless column_exists?(:whatsapp_calls, :recording_size)
  end

  def down
    remove_column :whatsapp_calls, :recording_size, if_exists: true if table_exists?(:whatsapp_calls)
    remove_column :whatsapp_calls, :recording_format, if_exists: true if table_exists?(:whatsapp_calls)
    remove_column :whatsapp_settings, :call_recording, if_exists: true if table_exists?(:whatsapp_settings)
  end
end
