# frozen_string_literal: true

# Encrypts the Meta access tokens LeadFlow keeps (FacebookAccount,
# LeadFlow#page_access_token). A token that leaks lets anyone read a Page's
# leads, so only ciphertext goes into the database.
#
# The key is derived from secret_key_base, so rotating that secret makes the
# stored tokens unreadable: every Facebook account then has to be connected
# again (decrypt returns nil, and the UI asks for a reconnect).
module MetaSecret
  module_function

  def encrypt(plain)
    return nil if plain.blank?

    encryptor.encrypt_and_sign(plain.to_s)
  end

  def decrypt(cipher)
    return nil if cipher.blank?

    encryptor.decrypt_and_verify(cipher)
  rescue ActiveSupport::MessageEncryptor::InvalidMessage, ActiveSupport::MessageVerifier::InvalidSignature
    nil
  end

  def encryptor
    @encryptor ||= begin
      key = ActiveSupport::KeyGenerator.new(Rails.application.secret_key_base, iterations: 1000)
                                       .generate_key('meta-access-tokens', 32)
      ActiveSupport::MessageEncryptor.new(key, cipher: 'aes-256-gcm')
    end
  end
end
