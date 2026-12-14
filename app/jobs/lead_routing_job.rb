# frozen_string_literal: true

# Every minute (sidekiq-cron, registered through EmailSchedule.apply!): runs
# LeadRouter on each company that has lead routing switched on.
#
# Only the companies in a Redis set are visited -- CrmSummaryController adds
# or removes a company when its routing settings are saved -- so a minute's
# run does not reconnect to every tenant database. In case the set is lost
# (Redis flushed) or a company's settings were edited some other way, the
# first run of each hour visits every company and rebuilds it.
#
# It never waits for ActiveJobTenantLock (taken by hand in #perform instead of
# around it): while another job holds the tenant connection, that minute is
# skipped and the next free one handles everything due. Waiting, each minute's
# run sat on a Sidekiq thread until the lock came free -- on production
# 2026-11-15/16 four of them queued up behind the nightly backup (37-223 s
# "Performed" times), then all ran back to back.
class LeadRoutingJob < ApplicationJob
  queue_as :default
  self.tenant_lock = false

  CRON_NAME = 'lead_routing'

  # Off in development unless LEAD_ROUTING_CRON=1: the local Sidekiq only
  # works the `pdf` queue, so an every-minute job would pile up in `default`.
  def self.cron_hash
    enabled = !Rails.env.development? || ENV['LEAD_ROUTING_CRON'] == '1'
    {
      CRON_NAME => {
        'cron' => "* * * * * #{EmailSchedule::ZONE}",
        'class' => name,
        'queue' => 'default',
        'status' => enabled ? 'enabled' : 'disabled',
        'description' => 'Lead routing: move leads nobody responded to within the set time to the next pool member (office hours only)'
      }
    }
  end

  def self.tenants_key
    "moc:lead_routing:#{Rails.env}:tenants"
  end

  def self.track(tenant, enabled)
    return if tenant.blank?

    Sidekiq.redis { |r| enabled ? r.sadd(tenants_key, tenant) : r.srem(tenants_key, tenant) }
  rescue StandardError => e
    Rails.logger.error("[LeadRoutingJob] could not record #{tenant}: #{e.class}: #{e.message}")
  end

  def perform(full_scan = nil)
    unless ActiveJobTenantLock::LOCK.try_enter
      Rails.logger.info('[LeadRoutingJob] skipped: another job holds the tenant connection')
      return
    end

    begin
      route(full_scan)
    ensure
      ActiveJobTenantLock::LOCK.exit
    end
  end

  private

  def route(full_scan)
    return unless redis { |r| r.set(lock_key, job_id, nx: true, ex: 10.minutes.to_i) }

    full = full_scan.nil? ? full_scan_due? : full_scan
    begin
      tenants(full).each do |tenant|
        ActiveRecord::Base.establish_connection("#{Rails.env}_#{tenant}".to_sym)
        settings = LeadRoutingSettings.current
        self.class.track(tenant, settings.enabled?) if full
        next unless settings.enabled?

        stats = LeadRouter.new(tenant: tenant, settings: settings).call
        Rails.logger.info("[LeadRoutingJob] #{tenant}: #{stats.to_h}") if stats.any?
      rescue StandardError => e
        # One broken company must not stop routing for the others.
        Rails.logger.error("[LeadRoutingJob] #{tenant}: #{e.class}: #{e.message}")
      end
    ensure
      redis { |r| r.del(lock_key) }
      ActiveRecord::Base.establish_connection(Rails.env.to_sym)
    end
  end

  def tenants(full)
    return DailyDigestJob.tenants if full

    known = DailyDigestJob.tenants
    Array(redis { |r| r.smembers(self.class.tenants_key) }) & known
  end

  def lock_key
    "moc:lead_routing:#{Rails.env}:lock"
  end

  # The hourly visit to every company, made by the first run of each hour
  # that gets the tenant connection. A fixed minute (:00) could be skipped
  # every hour: the daily report, activity alerts and backup all start on the
  # hour and may hold the lock then.
  def full_scan_due?
    # SET NX answers "OK" or nil.
    redis { |r| r.set("moc:lead_routing:#{Rails.env}:full_scan", job_id, nx: true, ex: 1.hour.to_i) }.present?
  end

  def redis(&block)
    Sidekiq.redis(&block)
  end
end
