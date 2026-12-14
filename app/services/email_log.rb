# History of the automatic emails for Developer Tools > Email Settings: every
# daily report and new-lead alert that was sent or failed, newest first.
#
# A capped Redis list rather than a table, for the same reason as
# EmailSchedule: it is global, and a table would need a migration on every
# tenant. The sidekiq and production logs hold the full detail.
module EmailLog
  LIMIT = 200

  Entry = Struct.new(:at, :kind, :company, :status, :detail, :recipients, keyword_init: true)

  module_function

  def key
    "moc:email_log:#{Rails.env}"
  end

  # kind: 'daily_report' | 'user_performance' | 'lead_alert' | 'activity' | 'test';
  # status: 'sent' | 'failed'
  def record(kind:, company:, status:, detail: nil, recipients: nil)
    entry = { at: Time.current.iso8601, kind: kind, company: company, status: status,
              detail: detail.to_s[0, 500], recipients: format_recipients(recipients) }
    Sidekiq.redis do |r|
      r.lpush(key, entry.to_json)
      r.ltrim(key, 0, LIMIT - 1)
    end
  rescue StandardError => e
    # Logging an email must never be the reason it fails.
    Rails.logger.error("[EmailLog] #{e.class}: #{e.message}")
  end

  def recent(limit = LIMIT)
    Sidekiq.redis { |r| r.lrange(key, 0, limit - 1) }.map do |json|
      data = JSON.parse(json)
      Entry.new(**data.symbolize_keys.slice(*Entry.members), at: Time.zone.parse(data['at']))
    end
  rescue StandardError => e
    Rails.logger.error("[EmailLog] #{e.class}: #{e.message}")
    []
  end

  # { to: [...], cc: [...], bcc: [...] } -> "to: a@x, b@y · cc: c@z"
  def format_recipients(recipients)
    return recipients.to_s unless recipients.is_a?(Hash)

    recipients.reject { |_, list| list.blank? }.map { |field, list| "#{field}: #{Array(list).join(', ')}" }.join(' · ')
  end
end
