# Dumps company databases and uploads them to S3 (BackupStore), at the time
# set on Developer Tools > Backup Settings (sidekiq-cron, BackupSettings), or
# on demand from that page, System Settings > Import/Export and the
# dashboard's backup button.
#
#   DbBackupJob.perform_later              # every company chosen in settings
#   DbBackupJob.perform_later('aazestate') # one company, chosen or not
#
# Without AWS set up the dump simply stays in shared/db_backup on this server,
# as before. With it, the local file is deleted once S3 has it, unless "keep a
# copy on the server" is ticked; S3 copies older than the retention are pruned.
#
# mysqldump connects with the company's own database.yml entry, so the job
# never switches ActiveRecord's tenant connection.
#
# No ActiveRecord at all (settings and BackupLog are in Redis, BackupStore is
# S3), so it opts out of ActiveJobTenantLock. Holding the lock for the whole
# nightly run (4-5 minutes on production, 2026-11-15/16) kept every other job
# waiting behind it on a Sidekiq thread: one LeadRoutingJob per minute, the
# balance jobs, CSV exports.
class DbBackupJob < ApplicationJob
  queue_as :default
  self.tenant_lock = false

  def perform(company = nil, requested_by = nil)
    settings = BackupSettings.settings
    companies = company ? [company] : settings[:companies]
    store = BackupStore.new(settings) if BackupSettings.aws_configured?(settings)
    companies.each do |name|
      # A second click while one is running, or a scheduled run on top of a
      # manual one, would dump the same database twice at once.
      lock = "moc:db_backup:#{Rails.env}:#{name}:lock"
      next unless Sidekiq.redis { |r| r.set(lock, job_id, nx: true, ex: 3.hours.to_i) }

      begin
        backup(name, settings, store, requested_by)
      ensure
        Sidekiq.redis { |r| r.del(lock) }
      end
    end
  end

  private

  def backup(company, settings, store, requested_by)
    config = Rails.configuration.database_configuration["#{Rails.env}_#{company}"]
    raise "No database.yml entry for #{Rails.env}_#{company}" unless config

    started = Time.zone.now
    path = ApplicationRecord.dump_database!(company, config)
    size = File.size(path)
    # A dump that died half way is a valid, nearly empty .gz. Never ship one
    # as a restore point (see BdBackupsController#import).
    raise "mysqldump wrote an empty file (#{size} bytes)" if size < 1024

    unless store
      BackupLog.record(company: company, status: 'local', by: requested_by,
                       detail: "#{readable(size)} saved on this server only: AWS is not set up")
      return
    end

    key = store.upload(company, path, started)
    pruned = store.prune(company, settings[:retention_days])
    FileUtils.rm_f(path) unless settings[:keep_local]
    detail = "#{readable(size)} to s3://#{store.bucket_name}/#{key} in #{(Time.zone.now - started).round}s"
    detail += "; removed #{pruned.size} older than #{settings[:retention_days]} days" if pruned.any?
    BackupLog.record(company: company, status: 'uploaded', detail: detail, by: requested_by)
  rescue StandardError => e
    # One company failing must not stop the others' backups. The local dump,
    # if there is one, is left in place.
    Rails.logger.error("[DbBackupJob] #{company}: #{e.class}: #{e.message}")
    BackupLog.record(company: company, status: 'failed', detail: "#{e.class}: #{e.message}", by: requested_by)
  end

  def readable(bytes)
    ActiveSupport::NumberHelper.number_to_human_size(bytes)
  end
end
