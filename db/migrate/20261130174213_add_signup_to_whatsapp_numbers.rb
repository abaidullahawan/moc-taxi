# frozen_string_literal: true

# Official numbers connected through Meta's Embedded Signup (WhatsappSignup).
#
#   whatsapp_numbers.pin_ciphertext      the number's two-step verification PIN,
#                                        encrypted (MetaSecret). Signup registers
#                                        the number with a random one; Meta asks
#                                        for it again to re-register.
#   whatsapp_numbers.registration_error  why registering the number on the
#                                        Cloud API failed (most often: it already
#                                        has a PIN of its own). Blank = fine.
#                                        Settings shows it with a "Finish setup"
#                                        form until registering succeeds.
#   whatsapp_numbers.token_expires_at    when the number's access token runs out:
#                                        signup tokens last 60 days and are
#                                        renewed before that (WhatsappTokenRefreshJob).
#                                        Blank = never, or not known.
#
# Central database, like whatsapp_numbers. Guarded, so running it against a
# tenant by mistake, or twice, is harmless.
class AddSignupToWhatsappNumbers < ActiveRecord::Migration[7.1]
  def up
    return unless table_exists?(:whatsapp_numbers)

    add_column :whatsapp_numbers, :pin_ciphertext, :text unless column_exists?(:whatsapp_numbers, :pin_ciphertext)
    add_column :whatsapp_numbers, :token_expires_at, :datetime unless column_exists?(:whatsapp_numbers, :token_expires_at)
    return if column_exists?(:whatsapp_numbers, :registration_error)

    add_column :whatsapp_numbers, :registration_error, :string
  end

  def down
    return unless table_exists?(:whatsapp_numbers)

    remove_column :whatsapp_numbers, :registration_error, if_exists: true
    remove_column :whatsapp_numbers, :token_expires_at, if_exists: true
    remove_column :whatsapp_numbers, :pin_ciphertext, if_exists: true
  end
end
