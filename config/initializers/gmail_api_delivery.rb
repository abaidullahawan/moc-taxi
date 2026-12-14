# Send all mail through the Gmail API (HTTPS) when its credentials are set;
# otherwise the SMTP settings in config/environments/*.rb stay in charge.
#
# Production needs this: its provider blocks outbound SMTP, so every email
# failed with Net::OpenTimeout. See lib/gmail_api_delivery.rb.
#
# Environment (set for both Passenger and Sidekiq, like GMAIL_APP_PASSWORD):
#   GMAIL_CLIENT_ID, GMAIL_CLIENT_SECRET  -- the Google Cloud OAuth client
#   GMAIL_REFRESH_TOKEN                   -- munchionclick@gmail.com, scope gmail.send
require Rails.root.join('lib/gmail_api_delivery')

ActiveSupport.on_load(:action_mailer) do
  add_delivery_method :gmail_api, GmailApiDelivery,
                      client_id: ENV['GMAIL_CLIENT_ID'],
                      client_secret: ENV['GMAIL_CLIENT_SECRET'],
                      refresh_token: ENV['GMAIL_REFRESH_TOKEN']

  # Runs after the environment file's `delivery_method = :smtp`, so it wins.
  self.delivery_method = :gmail_api if ENV['GMAIL_REFRESH_TOKEN'].present? && !Rails.env.test?
end
