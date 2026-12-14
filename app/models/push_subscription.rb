# One browser (or installed app) that agreed to receive push notifications for
# a user. The browser hands over an endpoint on its vendor's push service plus
# two keys; WebPushNotifier encrypts each message with those keys and POSTs it
# to the endpoint.
#
# An endpoint identifies a browser profile, not a person, so it is unique:
# whoever last signed in on that browser and synced (layouts/shared/_pwa_head)
# owns it. That is what stops a shared counter machine from showing the
# previous user's leads.
class PushSubscription < ApplicationRecord
  # Central DB, like User: the job that sends never picks a tenant.
  establish_connection Rails.env.to_sym

  # The push services browsers actually use. The server POSTs to whatever
  # endpoint is stored, so anything else (an internal address) is refused.
  PUSH_HOSTS = %w[
    fcm.googleapis.com android.googleapis.com
    push.services.mozilla.com
    push.apple.com
    notify.windows.com
  ].freeze

  # Old browsers are rarely unsubscribed explicitly; keep the newest few.
  PER_USER_LIMIT = 10

  belongs_to :user

  validates :endpoint, :p256dh, :auth, presence: true
  validate :endpoint_is_a_push_service

  def self.digest(endpoint)
    Digest::SHA256.hexdigest(endpoint.to_s)
  end

  def self.find_by_endpoint(endpoint)
    find_by(endpoint_digest: digest(endpoint))
  end

  # Creates or re-owns the subscription for this endpoint. Returns the record
  # (check #persisted? / #errors).
  def self.register(user, endpoint:, p256dh:, auth:, user_agent: nil)
    sub = find_or_initialize_by(endpoint_digest: digest(endpoint))
    sub.assign_attributes(user: user, endpoint: endpoint.to_s, p256dh: p256dh.to_s, auth: auth.to_s,
                          user_agent: user_agent.to_s.truncate(512).presence)
    sub.save
    prune_for(user) if sub.persisted?
    sub
  end

  def self.prune_for(user)
    extra = where(user_id: user.id).order(updated_at: :desc).offset(PER_USER_LIMIT).pluck(:id)
    where(id: extra).delete_all if extra.any?
  end

  private

  def endpoint_is_a_push_service
    uri = URI.parse(endpoint.to_s)
    host = uri.host.to_s.downcase
    ok = uri.is_a?(URI::HTTPS) && PUSH_HOSTS.any? { |h| host == h || host.end_with?(".#{h}") }
    errors.add(:endpoint, 'is not a supported push service') unless ok
  rescue URI::InvalidURIError
    errors.add(:endpoint, 'is not a valid URL')
  end
end
