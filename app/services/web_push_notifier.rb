# frozen_string_literal: true

# Sends a browser push notification to every subscribed browser of a user
# (PushSubscription), through the web-push gem.
#
#   WebPushNotifier.deliver(user_id, title: 'New lead', body: 'Ali Khan', url: '/leads/5', tag: 'lead-5')
#
# Keys (VAPID): the server signs every push with a key pair, and a browser only
# accepts pushes signed by the key it subscribed with. Set
#
#   VAPID_PUBLIC_KEY   VAPID_PRIVATE_KEY   (bundle exec ruby -rweb_push -e 'k = WebPush.generate_key; puts k.public_key, k.private_key')
#   VAPID_SUBJECT      optional, defaults to mailto:munchionclick@gmail.com
#
# in the environment of BOTH the web app (it hands the public key to the
# browser) and Sidekiq (it signs). Changing the pair silently orphans every
# existing subscription; the page re-subscribes each browser on its next visit.
# Without them, development generates a pair once into storage/; other
# environments send nothing and hide the "Turn on notifications" entry.
module WebPushNotifier
  module_function

  DEFAULT_SUBJECT = 'mailto:munchionclick@gmail.com'
  DEV_KEY_FILE = 'storage/vapid_development.json'

  # Gone for good: the browser unsubscribed, or the user cleared site data.
  GONE = [WebPush::ExpiredSubscription, WebPush::InvalidSubscription].freeze

  def configured?
    keys.present?
  end

  def public_key
    keys&.fetch(:public_key)
  end

  # Returns the number of browsers the push was accepted for.
  def deliver(user_id, title:, body:, url:, tag: nil)
    return 0 unless configured?

    message = { title: title, body: body, url: url, tag: tag }.compact.to_json
    PushSubscription.where(user_id: user_id).to_a.count do |sub|
      send_to(sub, message)
    end
  end

  def send_to(sub, message)
    WebPush.payload_send(
      message: message,
      endpoint: sub.endpoint,
      p256dh: sub.p256dh,
      auth: sub.auth,
      vapid: keys.merge(subject: ENV['VAPID_SUBJECT'].presence || DEFAULT_SUBJECT),
      ttl: 24.hours.to_i,
      urgency: 'high'
    )
    sub.update_column(:last_sent_at, Time.current)
    true
  rescue *GONE
    sub.destroy
    false
  rescue WebPush::Unauthorized => e
    # Signed with a key this browser did not subscribe with (the pair changed).
    # It re-subscribes on its next visit; this row is dead either way.
    Rails.logger.warn("[WebPush] subscription ##{sub.id} rejected our key (#{e.message.to_s.truncate(120)}); removed")
    sub.destroy
    false
  rescue WebPush::ResponseError, Net::OpenTimeout, Net::ReadTimeout, SocketError, Errno::ECONNREFUSED => e
    # The push service is having a moment: one missed notification, not a
    # reason to retry the job and re-send to the browsers that did get it.
    Rails.logger.error("[WebPush] subscription ##{sub.id}: #{e.class}: #{e.message.to_s.truncate(200)}")
    false
  end

  def keys
    return @keys if defined?(@keys)

    @keys =
      if ENV['VAPID_PUBLIC_KEY'].present? && ENV['VAPID_PRIVATE_KEY'].present?
        { public_key: ENV['VAPID_PUBLIC_KEY'], private_key: ENV['VAPID_PRIVATE_KEY'] }
      elsif Rails.env.development?
        development_keys
      end
  end

  def development_keys
    path = Rails.root.join(DEV_KEY_FILE)
    unless path.exist?
      pair = WebPush.generate_key
      FileUtils.mkdir_p(path.dirname)
      path.write({ public_key: pair.public_key, private_key: pair.private_key }.to_json)
    end
    JSON.parse(path.read).symbolize_keys.slice(:public_key, :private_key)
  rescue StandardError => e
    Rails.logger.error("[WebPush] no development keys: #{e.class}: #{e.message}")
    nil
  end
end
