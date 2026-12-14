# Emails each company what was created, edited or deleted since its last
# activity email (DigestMailer#activity), to the same Email To/CC/BCC as the
# daily report. Run by sidekiq-cron every 5 minutes to 12 hours, as set on
# Developer Tools > Email Settings (EmailSchedule); off stops the cron job.
#
# Unless switched off there, the email also lists today's and yesterday's
# follow-ups (FollowUpBrief) -- yesterday's with what was done about them --
# with the full list attached as a PDF. Those alone are reason enough to send,
# but at most once per FOLLOW_UP_GAP per company, so a 15-minute interval
# doesn't repeat the same list 96 times a day.
#
# The source is PaperTrail's versions table, which already records every
# create/update/destroy on 84 models with who did it -- so no model needs its
# own callback, and imports and API writes are covered like form saves.
#
# One email per company per run, and only when something in the chosen record
# kinds changed. A per-record email is not an option: one import wrote 2,079
# versions in a day, and Gmail caps a normal account at ~500 emails a day.
#
# No change is ever emailed twice: a per-company high-water mark (the highest
# version id already covered) lives in Redis and moves on only after the email
# is sent, or when there was nothing to send. A failed send leaves it, so the
# next run covers those changes plus anything newer, once. A lost mark
# restarts from "now" -- the failure mode is a missed email, never a repeat.
class ActivityAlertJob < ApplicationJob
  queue_as :default

  LIST_LIMIT = 100

  # A little under 12 hours, so the 12 AM / 12 PM runs never miss each other
  # over a few seconds of cron jitter.
  FOLLOW_UP_GAP = 11.hours + 30.minutes

  def perform
    settings = EmailSchedule.settings
    return if settings[:activity_interval].zero?
    # Overlapping runs (a slow send outlasting the interval) would read the
    # same mark; the second one simply skips.
    return unless redis { |r| r.set(lock_key, job_id, nx: true, ex: 30.minutes.to_i) }

    begin
      DailyDigestJob.tenants.each do |tenant|
        ActiveRecord::Base.establish_connection("#{Rails.env}_#{tenant}".to_sym)
        alert(tenant, settings)
      rescue StandardError => e
        # One broken company must not stop the others' emails.
        Rails.logger.error("[ActivityAlertJob] #{tenant}: #{e.class}: #{e.message}")
        EmailLog.record(kind: 'activity', company: tenant, status: 'failed', detail: "#{e.class}: #{e.message}")
      end
    ensure
      redis { |r| r.del(lock_key) }
      ActiveRecord::Base.establish_connection(Rails.env.to_sym)
    end
  end

  # The versions an activity email covers: after `last`, up to `top`, limited
  # to the kinds chosen on Email Settings. Shared with the preview page so it
  # shows exactly what the next email would contain.
  def self.versions_between(last, top, settings)
    versions = PaperTrail::Version.where(id: (last + 1)..top)
    versions = versions.where(item_type: EmailSchedule.item_types_for(settings[:activity_types])) unless settings[:activity_everything]
    # New leads already get their own email within a minute (NewLeadAlertJob).
    versions = versions.where.not(item_type: 'Lead', event: 'create') if settings[:lead_alerts]
    versions.order(:id)
  end

  def self.mark_key(tenant)
    "moc:activity_alert:#{Rails.env}:#{tenant}:last_version_id"
  end

  private

  def alert(tenant, settings)
    return unless ActiveRecord::Base.connection.data_source_exists?('versions')

    top = PaperTrail::Version.maximum(:id).to_i
    stored = redis { |r| r.get(self.class.mark_key(tenant)) }
    # First run for a company: start from now, never from its whole history.
    # Its follow-ups still go out.
    last = stored.nil? ? top : stored.to_i

    versions = top > last ? self.class.versions_between(last, top, settings).to_a : []

    digest = DailyDigest.new(tenant)
    feed = ActivityFeed.new(versions)
    changes = feed.changes
    follow_ups = FollowUpBrief.new if settings[:activity_follow_ups] && redis { |r| r.get(follow_ups_key(tenant)) }.nil?
    follow_ups = nil unless follow_ups&.any?
    if (changes.any? || follow_ups) && digest.recipients?
      times = versions.map(&:created_at)
      DigestMailer.activity(digest, feed, times.min, times.max, follow_ups: follow_ups).deliver_now
      EmailLog.record(kind: 'activity', company: tenant, status: 'sent', detail: log_detail(changes, follow_ups),
                      recipients: digest.recipients)
      redis { |r| r.set(follow_ups_key(tenant), Time.current.to_i, ex: FOLLOW_UP_GAP.to_i) } if follow_ups
    end
    advance(tenant, top)
  end

  def log_detail(changes, follow_ups)
    parts = []
    if changes.any?
      parts << "#{changes.size} #{'change'.pluralize(changes.size)}: " \
               "#{changes.group_by(&:section).map { |section, list| "#{list.size} #{section.downcase}" }.join(', ')}"
    end
    if follow_ups
      parts << "follow-ups: #{follow_ups.today_items.size} today, #{follow_ups.yesterday_items.size} yesterday"
    end
    parts.join('; ')
  end

  def advance(tenant, top)
    redis { |r| r.set(self.class.mark_key(tenant), top) }
  end

  def follow_ups_key(tenant)
    "moc:activity_alert:#{Rails.env}:#{tenant}:follow_ups_sent"
  end

  def lock_key
    "moc:activity_alert:#{Rails.env}:lock"
  end

  def redis(&block)
    Sidekiq.redis(&block)
  end
end
