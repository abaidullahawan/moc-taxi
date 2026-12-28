# Replaces one company's database with a dump, from Developer Tools >
# Database Import/Export (DatabaseTransfer).
#
#   DbImportJob.perform_later('demo', { 'upload' => path, 'name' => 'x.sql.gz' }, 'Dev')
#   DbImportJob.perform_later('demo', { 'backup_of' => 'aazestate' }, 'Dev')
#
# In order:
#   1. a safety dump of the database as it is now, on this server, so the
#      import can be undone from that company's System Settings > Import/Export
#   2. every table and view in it is dropped -- the database itself is kept,
#      because dropping it unsets the default database of every connection the
#      web workers hold, and their next query fails with "No database selected"
#   3. the dump is loaded with the mysql client
#   4. pending migrations run against that database only (its own migration
#      context, not db:migrate, which migrates every tenant and re-dumps
#      db/schema.rb), so an older dump comes up to the current schema
#   5. sales, purchases and orders of a dump from before the voucher split are
#      copied into the tables the screens and reports read (LegacyVoucherCopy);
#      without it they all show 0. The import stands if this step fails.
#
# Steps 4 and 5 switch ActiveRecord's connection, so this keeps the tenant lock and
# puts the connection back afterwards.
class DbImportJob < ApplicationJob
  queue_as :default

  def perform(company, source, requested_by = nil)
    source = source.to_h.stringify_keys
    config = DatabaseTransfer.config_for(company)
    raise ArgumentError, "No database.yml entry for #{Rails.env}_#{company}" unless config

    started = Time.zone.now
    unless lock!(company)
      return log(company, 'failed', "Import of #{label(source)} not started: an import or export of #{company} is already running.",
                 requested_by)
    end

    begin
      file = resolve(source)
      DatabaseTransfer.check_dump!(file)

      safety = ApplicationRecord.dump_database!(company, config)
      log(company, 'local', "Safety copy before import: #{File.basename(safety)} (#{readable(File.size(safety))})", requested_by)

      dropped = drop_everything(config)
      load_dump(file, config)
      migrated = migrate(company)
      copied = copy_legacy_vouchers(company, requested_by)

      log(company, 'restored',
          "Imported #{label(source)} (#{readable(File.size(file))}) in #{(Time.zone.now - started).round}s: " \
          "replaced #{dropped} #{'table'.pluralize(dropped)}, #{migrated}, #{copied}. Safety copy: #{File.basename(safety)}",
          requested_by)
    rescue StandardError => e
      Rails.logger.error("[DbImportJob] #{company}: #{e.class}: #{e.message}")
      hint = safety ? " The database may be half loaded: restore #{File.basename(safety)} from #{company}'s Import/Export page." : ''
      log(company, 'failed', "Import of #{label(source)} failed: #{e.class.name.demodulize}: #{e.message.to_s.chomp('.')}.#{hint}", requested_by)
    ensure
      FileUtils.rm_f(source['upload']) if source['upload']
      FileUtils.rm_f(@downloaded) if @downloaded
      unlock!(company)
    end
  end

  private

  # Both locks: DbBackupJob skips a company whose lock is taken, so the
  # nightly backup cannot dump a half-loaded database either.
  def lock!(company)
    Sidekiq.redis do |r|
      next false unless r.set(DatabaseTransfer.import_lock(company), job_id, nx: true, ex: 3.hours.to_i)
      next true if r.set(DatabaseTransfer.export_lock(company), job_id, nx: true, ex: 3.hours.to_i)

      r.del(DatabaseTransfer.import_lock(company))
      false
    end
  end

  def unlock!(company)
    Sidekiq.redis do |r|
      [DatabaseTransfer.import_lock(company), DatabaseTransfer.export_lock(company)].each do |key|
        r.del(key) if r.get(key) == job_id
      end
    end
  end

  def resolve(source)
    if source['upload']
      path = source['upload'].to_s
      inside = File.expand_path(path).start_with?(DatabaseTransfer.import_dir.to_s + File::SEPARATOR)
      raise ArgumentError, 'The uploaded file is gone (it may already have been imported).' unless inside && File.file?(path)

      return path
    end

    other = source['backup_of'].to_s
    raise ArgumentError, "Unknown company #{other}" unless DatabaseTransfer.tenants.include?(other)

    backup = DatabaseTransfer.latest_backup(other)
    raise ArgumentError, "#{other} has no backup yet. Export it first." unless backup
    return backup.path unless backup.cloud?

    @downloaded = DatabaseTransfer.import_dir.join("#{SecureRandom.hex(6)}_#{backup.name}")
    BackupStore.new.download_to(other, backup.key, @downloaded)
    @downloaded.to_s
  end

  # Views first (they reference tables), then every table in one statement
  # with foreign key checks off. Returns how many tables there were.
  def drop_everything(config)
    client = Mysql2::Client.new(host: config['host'] || '127.0.0.1', port: (config['port'] || 3306).to_i,
                                username: config['username'], password: config['password'].to_s,
                                database: config['database'])
    rows = client.query('SHOW FULL TABLES').map(&:values)
    quote = ->(name) { "`#{name.to_s.gsub('`', '``')}`" }
    views  = rows.select { |_, type| type == 'VIEW' }.map(&:first)
    tables = rows.reject { |_, type| type == 'VIEW' }.map(&:first)

    client.query('SET FOREIGN_KEY_CHECKS = 0')
    client.query("DROP VIEW IF EXISTS #{views.map(&quote).join(', ')}") if views.any?
    client.query("DROP TABLE IF EXISTS #{tables.map(&quote).join(', ')}") if tables.any?
    client.query('SET FOREIGN_KEY_CHECKS = 1')
    tables.size
  ensure
    client&.close
  end

  def load_dump(file, config)
    conn = [
      "-h #{Shellwords.escape(config['host'] || '127.0.0.1')}",
      "-P #{Shellwords.escape((config['port'] || 3306).to_s)}",
      "-u#{Shellwords.escape(config['username'].to_s)}"
    ].join(' ')
    target = Shellwords.escape(config['database'].to_s)
    command = if DatabaseTransfer.gzip?(file)
                "set -o pipefail; gunzip < #{Shellwords.escape(file)} | mysql #{conn} #{target}"
              else
                "mysql #{conn} #{target} < #{Shellwords.escape(file)}"
              end
    output = IO.popen({ 'MYSQL_PWD' => config['password'].to_s }, ['bash', '-c', "#{command} 2>&1"], &:read)
    return if $CHILD_STATUS.success?

    raise "mysql could not load the dump: #{output.to_s.strip.lines.last(3).join(' ').presence || "exit #{$CHILD_STATUS.exitstatus}"}"
  end

  def migrate(company)
    on_tenant(company) do
      context = ActiveRecord::Base.connection.migration_context
      pending = context.migrations.map(&:version) - context.get_all_versions
      ActiveRecord::Migration.suppress_messages { context.migrate }
      "#{pending.size} #{'migration'.pluralize(pending.size)} run"
    end
  end

  # The database is complete by now, so a failure here is logged on its own
  # rather than as a failed import. Each part of the copy is one transaction and
  # skips what is already there, so it can simply be run again.
  def copy_legacy_vouchers(company, requested_by)
    on_tenant(company) { LegacyVoucherCopy.report }
  rescue StandardError => e
    Rails.logger.error("[DbImportJob] #{company}: old sales/purchases not copied: #{e.class}: #{e.message}")
    log(company, 'failed', "Old sales and purchases not copied: #{e.class.name.demodulize}: " \
                           "#{e.message.to_s.lines.first.to_s.strip.truncate(300)}", requested_by)
    'old sales and purchases NOT copied (see History)'
  end

  # ApplicationRecord is a plain abstract class with a pool of its own, so
  # both it and ActiveRecord::Base are pointed at the company (a migration
  # that touches a model goes through ApplicationRecord) and both put back.
  def on_tenant(company)
    previous = [ActiveRecord::Base, ApplicationRecord].to_h do |klass|
      [klass, (klass.connection_db_config rescue nil)]
    end
    key = "#{Rails.env}_#{company}".to_sym
    ActiveRecord::Base.establish_connection(key)
    ApplicationRecord.establish_connection(key)
    yield
  ensure
    previous&.each { |klass, config| klass.establish_connection(config) if config }
    Thread.current[:ar_connection_key] = nil
  end

  def label(source)
    source['upload'] ? (source['name'].presence || 'an uploaded file') : "#{source['backup_of']}'s latest backup"
  end

  def log(company, status, detail, by)
    BackupLog.record(company: company, status: status, detail: detail, by: by)
  end

  def readable(bytes)
    ActiveSupport::NumberHelper.number_to_human_size(bytes)
  end
end
