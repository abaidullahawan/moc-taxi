# Emails every company that uses the CRM how each of its users did the
# previous day (DigestMailer#performance, built from UserPerformanceDigest),
# to the same Email To / CC / BCC as the daily report. Scheduled by
# sidekiq-cron at the daily report's time, on its own switch on Developer
# Tools > Email Settings (EmailSchedule); `rake digest:performance` and that
# page's Send menu run it by hand. Every send and failure lands in EmailLog.
#
# Same guarantees as DailyDigestJob: a Redis marker per company and date is
# claimed before sending and released only if the send fails, so Sidekiq's
# retry re-sends only the companies that failed. FORCE bypasses the marker.
class UserPerformanceJob < ApplicationJob
  queue_as :default

  def perform(date = nil, only_tenant = nil, dry_run = false, force = false)
    date = date.present? ? Date.parse(date.to_s) : Time.zone.yesterday
    failed = []

    DailyDigestJob.tenants.each do |tenant|
      next if only_tenant.present? && tenant != only_tenant

      ActiveRecord::Base.establish_connection("#{Rails.env}_#{tenant}".to_sym)
      digest = UserPerformanceDigest.new(tenant, date)
      sent_to = digest.recipients.reject { |_, list| list.empty? }.map { |field, list| "#{field}: #{list.join(', ')}" }.join(' | ')

      if !digest.recipients?
        say "#{tenant}: skipped, no user in this company has Email To/CC/BCC filled in"
      elsif !digest.crm_in_use?
        say "#{tenant}: skipped, no CRM work in the #{UserPerformanceDigest::IN_USE_DAYS} days to #{date}"
      elsif dry_run
        say "#{tenant} -> #{sent_to}"
        digest.rows.each { |row| say "  #{row.name}: #{row.actions} actions, #{row.calls} calls, #{row.visits} visits, #{row.closed} closed, #{row.overdue} overdue" }
      elsif !force && !claim(tenant, date)
        say "#{tenant}: already sent for #{date}, skipped"
      else
        begin
          DigestMailer.performance(digest).deliver_now
        rescue StandardError
          release(tenant, date)
          raise
        end
        say "#{tenant}: sent for #{date} (#{sent_to})"
        EmailLog.record(kind: 'user_performance', company: tenant, status: 'sent',
                        detail: "User performance for #{date.strftime('%d %b %Y')}#{' (sent by hand)' if force}",
                        recipients: digest.recipients)
      end
    rescue StandardError => e
      # One broken company must not stop the rest from getting their email.
      failed << tenant
      say "#{tenant}: FAILED #{e.class}: #{e.message}"
      EmailLog.record(kind: 'user_performance', company: tenant, status: 'failed',
                      detail: "User performance for #{date.strftime('%d %b %Y')}: #{e.class}: #{e.message}")
    end

    raise "User performance email failed for #{failed.join(', ')}; Sidekiq will retry those" if failed.any?
  ensure
    ActiveRecord::Base.establish_connection(Rails.env.to_sym)
  end

  private

  def marker(tenant, date)
    "moc:user_performance:#{Rails.env}:#{tenant}:#{date.iso8601}"
  end

  def claim(tenant, date)
    Sidekiq.redis { |r| r.set(marker(tenant, date), Time.current.iso8601, nx: true, ex: 7.days.to_i) }
  end

  def release(tenant, date)
    Sidekiq.redis { |r| r.del(marker(tenant, date)) }
  end

  def say(message)
    line = "[UserPerformanceJob] #{message}"
    Rails.logger.info(line)
    puts line
  end
end
