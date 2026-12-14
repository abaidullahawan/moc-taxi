# History of database backups for Developer Tools > Backup Settings: every
# dump, upload, failure and delete, newest first. A capped Redis list, like
# EmailLog and for the same reasons.
module BackupLog
  LIMIT = 300

  Entry = Struct.new(:at, :company, :status, :detail, :by, keyword_init: true)

  module_function

  def key
    "moc:backup_log:#{Rails.env}"
  end

  # status: 'uploaded' | 'local' | 'failed' | 'deleted' | 'restored'
  def record(company:, status:, detail: nil, by: nil)
    entry = { at: Time.current.iso8601, company: company, status: status, detail: detail.to_s[0, 500], by: by }
    Sidekiq.redis do |r|
      r.lpush(key, entry.to_json)
      r.ltrim(key, 0, LIMIT - 1)
    end
  rescue StandardError => e
    Rails.logger.error("[BackupLog] #{e.class}: #{e.message}")
  end

  def recent(limit = LIMIT)
    Sidekiq.redis { |r| r.lrange(key, 0, limit - 1) }.map do |json|
      data = JSON.parse(json)
      Entry.new(**data.symbolize_keys.slice(*Entry.members), at: Time.zone.parse(data['at']))
    end
  rescue StandardError => e
    Rails.logger.error("[BackupLog] #{e.class}: #{e.message}")
    []
  end
end
