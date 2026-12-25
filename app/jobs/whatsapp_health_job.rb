# frozen_string_literal: true

# Every 30 minutes: restarts the connection of each QR-linked number that
# says "open" but has stopped receiving (WhatsappHealth#quiet), at most once
# per WhatsappHealth::RESTART_EVERY each. A connection gone stale on the
# gateway's side comes back from this; one that WhatsApp itself has dropped
# does not, and Settings → WhatsApp then asks for the phone to re-link it.
#
# Also one lagging number per run (WhatsappHealth#lagging: receiving only
# held-back messages, hours late), the one furthest behind: each restart
# releases its next held-back batch, so it is restarted every run until
# messages arrive on time again. One a run, because each batch floods the
# gateway and the app with webhooks (2026-12-15: several at once filled
# Passenger's queue).
#
class WhatsappHealthJob < ApplicationJob
  queue_as :default
  self.tenant_lock = false

  CRON_NAME = 'whatsapp_health'

  # Off in development (the local Sidekiq only works the `pdf` queue, and the
  # gateway is production's) unless WHATSAPP_HEALTH_CRON=1.
  def self.cron_hash
    enabled = !Rails.env.development? || ENV['WHATSAPP_HEALTH_CRON'] == '1'
    {
      CRON_NAME => {
        'cron' => "*/30 * * * * #{EmailSchedule::ZONE}",
        'class' => name,
        'queue' => 'default',
        'status' => enabled ? 'enabled' : 'disabled',
        'description' => 'Restart WhatsApp numbers that show Linked but have stopped receiving messages'
      }
    }
  end

  # The labels of the numbers restarted.
  def perform(now = Time.current)
    tidy_cache
    return [] unless EvolutionApi.configured?

    states = EvolutionApi.instances
    numbers = WhatsappNumber.where(provider: 'evolution').to_a.index_by(&:id)
    health = WhatsappHealth.for(numbers.values, states, now: now)
    quiet = health.select { |id, status| status.quiet? && WhatsappHealth.restart_due?(numbers[id], now: now) }.keys
    lagging = health.select do |id, status|
      status.lagging? && WhatsappHealth.restart_due?(numbers[id], now: now, every: WhatsappHealth::LAG_RESTART_EVERY)
    end.max_by { |_, status| status.late_count }&.first
    (quiet + [lagging].compact).filter_map do |id|
      number = numbers[id]
      status = health[id]
      WhatsappHealth.restart!(number, now: now)
      why = if status.quiet?
              "nothing received since #{status.last_in || 'over ' + WhatsappHealth::WINDOW.inspect}"
            else
              "#{status.late_count} late arrival(s), none on time since #{status.on_time_at || 'ever'}"
            end
      Rails.logger.info("[WhatsappHealth] restarted #{number.instance} (#{number.company}): #{why}")
      number.label
    rescue EvolutionApi::Error => e
      Rails.logger.warn("[WhatsappHealth] #{number.instance}: restart failed: #{e.message}")
      nil
    end
  rescue EvolutionApi::Error => e
    Rails.logger.warn("[WhatsappHealth] gateway not reachable: #{e.message}")
    []
  end

  # WhatsappCache is a file store, which never removes an expired entry on
  # its own: each run deletes them, so the folder does not keep growing.
  def tidy_cache
    WhatsappCache.store.cleanup
  rescue StandardError => e
    Rails.logger.warn("[WhatsappHealth] cache not tidied: #{e.class}: #{e.message}")
  end
end
