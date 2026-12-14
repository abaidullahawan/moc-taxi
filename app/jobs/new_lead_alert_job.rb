# Emails a company's recipients (Email To/CC/BCC on its users, as for the
# daily report) about every lead created since the last alert.
#
# Lead#after_create_commit calls NewLeadAlertJob.schedule. The job runs a
# minute later, so a CSV import or a burst of API leads arrives as one email
# rather than hundreds.
#
# No lead is ever alerted twice:
#   * a per-company high-water mark -- the highest lead id already alerted --
#     lives in Redis and only moves forward AFTER the email is sent. A failed
#     send leaves it alone, so Sidekiq's retry sends the same batch once;
#   * a per-company lock stops two jobs from sending the same batch;
#   * leads whose created_at is more than a day old are skipped. The CRM
#     migrator creates leads and then back-dates them to the original record,
#     and those are history, not new leads.
# If the mark is ever lost (Redis flushed), it restarts from "now" -- the
# failure mode is a missed alert, never a repeat. The daily report lists
# every lead regardless.
class NewLeadAlertJob < ApplicationJob
  queue_as :default

  DELAY = 1.minute
  MAX_AGE = 1.day
  LIST_LIMIT = 25

  def self.schedule(tenant)
    # Scheduled even when alerts are switched off on Developer Tools > Email
    # Settings: the job then only moves the high-water mark on (see #alert),
    # so switching alerts back on doesn't send every lead from the off period.
    #
    # One pending job per company: the rest of a burst rides along with it.
    return unless Sidekiq.redis { |r| r.set(key(tenant, :pending), 1, nx: true, ex: 10.minutes.to_i) }

    set(wait: DELAY).perform_later(tenant)
  end

  # The company key ("pos" for production_pos) of a database name. The
  # connection's own config name is "primary" whichever tenant it points at,
  # so the database is the only reliable handle. First match wins, the same
  # key `rake digest:daily` keeps when two entries share a database.
  def self.tenant_for_database(database)
    prefix = "#{Rails.env}_"
    key, = Rails.configuration.database_configuration.find do |name, config|
      name.start_with?(prefix) && config['database'] == database
    end
    key&.delete_prefix(prefix)
  end

  def self.key(tenant, name)
    "moc:new_lead_alert:#{Rails.env}:#{tenant}:#{name}"
  end

  def perform(tenant)
    # Cleared before querying: a lead committed after this line schedules a
    # new job; one committed before it is picked up by the query below.
    redis { |r| r.del(self.class.key(tenant, :pending)) }
    unless redis { |r| r.set(self.class.key(tenant, :lock), job_id, nx: true, ex: 5.minutes.to_i) }
      return self.class.set(wait: DELAY).perform_later(tenant)
    end

    begin
      ActiveRecord::Base.establish_connection("#{Rails.env}_#{tenant}".to_sym)
      alert(tenant)
    ensure
      redis { |r| r.del(self.class.key(tenant, :lock)) }
    end
  end

  private

  def alert(tenant)
    top = Lead.with_deleted.maximum(:id).to_i
    last = redis { |r| r.get(self.class.key(tenant, :last_id)) }&.to_i || starting_mark
    return if top <= last

    leads = Lead.where(id: (last + 1)..top).where('created_at >= ?', MAX_AGE.ago)
                .order(:id).preload(:contact, :lead_source, :lead_project, :assigned_user).to_a
    digest = DailyDigest.new(tenant)
    # With alerts switched off this run only moves the mark on (see .schedule).
    if leads.any? && digest.recipients? && EmailSchedule.lead_alerts_enabled?
      begin
        DigestMailer.new_leads(digest, leads.first(LIST_LIMIT), leads.size).deliver_now
      rescue StandardError => e
        EmailLog.record(kind: 'lead_alert', company: tenant, status: 'failed',
                        detail: "#{leads.size} new #{'lead'.pluralize(leads.size)}: #{e.class}: #{e.message}")
        raise
      end
      EmailLog.record(kind: 'lead_alert', company: tenant, status: 'sent',
                      detail: "#{leads.size} new #{'lead'.pluralize(leads.size)}: #{leads.first(3).map(&:name).join(', ')}#{' …' if leads.size > 3}",
                      recipients: digest.recipients)
    end
    # Moved on even when nobody is subscribed, so adding an address later
    # doesn't bring a flood of old leads with it.
    redis { |r| r.set(self.class.key(tenant, :last_id), top) }
  end

  # First run for a company: alert leads from the last few minutes only.
  def starting_mark
    Lead.with_deleted.where('created_at < ?', 10.minutes.ago).maximum(:id).to_i
  end

  def redis(&block)
    Sidekiq.redis(&block)
  end
end
