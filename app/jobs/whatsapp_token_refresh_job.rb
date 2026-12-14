# frozen_string_literal: true

# Keeps official WhatsApp numbers' access tokens alive. Numbers connected
# through Embedded Signup (WhatsappSignup) get a token that lasts 60 days;
# Meta swaps one that has not expired yet for a fresh 60 days. Once a day,
# every token ending within RENEW_WITHIN is renewed, so a few failed days in a
# row still leave time. A token that keeps failing reaches the last
# WhatsappNumber::TOKEN_WARN_WITHIN days, and Settings → WhatsApp asks for a
# reconnect ("Connect WhatsApp" again replaces the token on the same number).
#
# Only the central whatsapp_numbers table: no tenant, so no tenant lock.
class WhatsappTokenRefreshJob < ApplicationJob
  queue_as :default
  self.tenant_lock = false

  CRON_NAME = 'whatsapp_token_refresh'
  RENEW_WITHIN = 15.days

  # Daily at 05:15 Pakistan time. Off in development (the local Sidekiq only
  # works the `pdf` queue) unless WHATSAPP_TOKEN_CRON=1.
  def self.cron_hash
    enabled = !Rails.env.development? || ENV['WHATSAPP_TOKEN_CRON'] == '1'
    {
      CRON_NAME => {
        'cron' => "15 5 * * * #{EmailSchedule::ZONE}",
        'class' => name,
        'queue' => 'default',
        'status' => enabled ? 'enabled' : 'disabled',
        'description' => 'Renew official WhatsApp numbers\' 60-day Meta access tokens before they run out'
      }
    }
  end

  def self.due
    WhatsappNumber.where(provider: 'cloud').where(token_expires_at: Time.current..RENEW_WITHIN.from_now)
  end

  # The number of tokens renewed.
  def perform
    return 0 unless MetaGraph.configured?

    self.class.due.to_a.count { |number| WhatsappSignup.renew_token(number) }
  end
end
