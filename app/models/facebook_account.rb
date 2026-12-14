# A Facebook login connected to one company for Lead Automations (LeadFlow):
# "Continue with Facebook" on /automations stores the person's long-lived
# user token here, and the flow builder lists that person's Pages with it.
#
# Central database, like ApiToken: the webhook path has no tenant.
class FacebookAccount < ApplicationRecord
  establish_connection Rails.env.to_sym

  has_many :lead_flows, dependent: :nullify

  validates :company, :fb_user_id, presence: true

  scope :for_company, ->(company) { where(company: company) }

  def access_token
    MetaSecret.decrypt(access_token_ciphertext)
  end

  def access_token=(raw)
    self.access_token_ciphertext = MetaSecret.encrypt(raw)
  end

  # Unreadable (secret_key_base rotated) or past Meta's expiry: reconnect.
  def needs_reconnect?
    access_token.blank? || (token_expires_at.present? && token_expires_at <= Time.current)
  end
end
