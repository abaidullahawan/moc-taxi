# A Google login connected to one company for Lead Automations' "Add row to
# Google Sheet" step (LeadFlowSheet). "Sign in with Google" on /automations
# stores the refresh token here; the access token is refreshed on use.
#
# Scope is drive.file: the CRM can only open spreadsheets it created or the
# user picked with the Google Picker, never the rest of their Drive.
#
# Central database, like FacebookAccount.
class GoogleAccount < ApplicationRecord
  establish_connection Rails.env.to_sym

  validates :company, :google_user_id, presence: true

  scope :for_company, ->(company) { where(company: company) }

  def refresh_token
    MetaSecret.decrypt(refresh_token_ciphertext)
  end

  def refresh_token=(raw)
    self.refresh_token_ciphertext = MetaSecret.encrypt(raw)
  end

  def needs_reconnect?
    refresh_token.blank?
  end

  # A live access token, refreshed when within a minute of expiry.
  # Raises GoogleApi::Error (auth? = true when the user revoked access).
  def access_token!
    cached = MetaSecret.decrypt(access_token_ciphertext)
    return cached if cached.present? && access_token_expires_at&.>(1.minute.from_now)

    token = GoogleApi.refresh(refresh_token)
    update_columns(access_token_ciphertext: MetaSecret.encrypt(token[:access_token]),
                   access_token_expires_at: token[:expires_at], updated_at: Time.current)
    token[:access_token]
  end

  def label
    email.presence || name
  end
end
