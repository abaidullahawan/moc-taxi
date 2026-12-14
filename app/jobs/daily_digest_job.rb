# Emails every company its daily report (DigestMailer#daily, with the PDF of
# every entry) for the previous day. Scheduled by sidekiq-cron at the time set
# on Developer Tools > Email Settings (EmailSchedule, default 09:00
# Asia/Karachi); `rake digest:daily` and that page's Send buttons run it by
# hand. Every send and failure lands in EmailLog for that page's history.
#
# A company never gets the same day twice: a Redis marker per company and date
# is claimed before sending and released only if the send fails. A company
# that fails is retried by Sidekiq's retry -- the ones already sent are
# skipped by their marker. FORCE bypasses the marker for manual re-sends.
class DailyDigestJob < ApplicationJob
  queue_as :default

  def perform(date = nil, only_tenant = nil, dry_run = false, force = false)
    date = date.present? ? Date.parse(date.to_s) : Time.zone.yesterday
    failed = []

    tenants.each do |tenant|
      next if only_tenant.present? && tenant != only_tenant

      ActiveRecord::Base.establish_connection("#{Rails.env}_#{tenant}".to_sym)
      digest = DailyDigest.new(tenant, date)
      sent_to = digest.recipients.reject { |_, list| list.empty? }.map { |field, list| "#{field}: #{list.join(', ')}" }.join(' | ')

      if !digest.recipients?
        say "#{tenant}: skipped, no user in this company has Email To/CC/BCC filled in"
      elsif dry_run
        say "#{tenant} -> #{sent_to}"
        digest.rows.each { |row| say "  #{row.label}: #{row.count} #{row.amount}" }
      elsif !force && !claim(tenant, date)
        say "#{tenant}: already sent for #{date}, skipped"
      else
        begin
          DigestMailer.daily(digest).deliver_now
        rescue StandardError
          release(tenant, date)
          raise
        end
        say "#{tenant}: sent for #{date} (#{sent_to})"
        EmailLog.record(kind: 'daily_report', company: tenant, status: 'sent',
                        detail: "Report for #{date.strftime('%d %b %Y')}#{' (sent by hand)' if force}",
                        recipients: digest.recipients)
      end
    rescue StandardError => e
      # One broken company must not stop the rest from getting their email.
      failed << tenant
      say "#{tenant}: FAILED #{e.class}: #{e.message}"
      EmailLog.record(kind: 'daily_report', company: tenant, status: 'failed',
                      detail: "Report for #{date.strftime('%d %b %Y')}: #{e.class}: #{e.message}")
    end

    raise "Daily report failed for #{failed.join(', ')}; Sidekiq will retry those" if failed.any?
  ensure
    ActiveRecord::Base.establish_connection(Rails.env.to_sym)
  end

  # Company keys ("pos" for production_pos). Two keys pointing at one
  # database would email that owner twice, so each database counts once.
  def self.tenants
    prefix = "#{Rails.env}_"
    Rails.configuration.database_configuration
         .select { |key, _| key.start_with?(prefix) }
         .uniq { |_, config| config['database'] }
         .map { |key, _| key.delete_prefix(prefix) }
  end

  private

  def tenants
    self.class.tenants
  end

  def marker(tenant, date)
    "moc:daily_digest:#{Rails.env}:#{tenant}:#{date.iso8601}"
  end

  def claim(tenant, date)
    Sidekiq.redis { |r| r.set(marker(tenant, date), Time.current.iso8601, nx: true, ex: 7.days.to_i) }
  end

  def release(tenant, date)
    Sidekiq.redis { |r| r.del(marker(tenant, date)) }
  end

  def say(message)
    line = "[DailyDigestJob] #{message}"
    Rails.logger.info(line)
    puts line
  end
end
