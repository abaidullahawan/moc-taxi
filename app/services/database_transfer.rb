# Developer Tools > Database Import/Export (PosSettingsController#database_transfer):
# export any company's database and download it, or replace a company's
# database with an uploaded dump or another company's latest backup.
#
# Exports are the ordinary backups (DbBackupJob -> S3, or this server when AWS
# is not set up). Imports run in DbImportJob. Both are logged in BackupLog, so
# they also show on Backup Settings > History.
module DatabaseTransfer
  # Uploaded dumps wait here until DbImportJob loads (and deletes) them. Under
  # shared/ so the job on the same host finds them; never served.
  def self.import_dir
    ApplicationRecord.db_backup_root.join('imports').tap { |dir| FileUtils.mkdir_p(dir) }
  end

  EXTENSIONS = %w[.sql .gz].freeze

  # The newest backup of a company, wherever it is: S3 or this server.
  Backup = Struct.new(:company, :name, :at, :size, :key, :path, keyword_init: true) do
    def cloud?
      key.present?
    end
  end

  module_function

  def tenants
    BackupSettings.tenants
  end

  def config_for(company)
    Rails.configuration.database_configuration["#{Rails.env}_#{company}"]
  end

  # --- locks -----------------------------------------------------------------

  # DbBackupJob's own lock, so an import and an export of one company never
  # overlap (a dump of a half-loaded database is worse than none).
  def export_lock(company)
    "moc:db_backup:#{Rails.env}:#{company}:lock"
  end

  def import_lock(company)
    "moc:db_import:#{Rails.env}:#{company}:lock"
  end

  # :import, :export or nil.
  def busy(company)
    Sidekiq.redis do |r|
      if r.exists(import_lock(company)).to_i.positive? then :import
      elsif r.exists(export_lock(company)).to_i.positive? then :export
      end
    end
  rescue StandardError
    nil
  end

  # --- the newest backup -----------------------------------------------------

  def latest_backup(company)
    [latest_cloud(company), latest_local(company)].compact.max_by(&:at)
  end

  def latest_cloud(company)
    return unless BackupStore.configured?

    found = BackupStore.new.list(company).first
    found && Backup.new(company: company, name: found.name, at: found.at, size: found.size, key: found.key)
  end

  # Dumps on this server: <root>/<date>/<company>/<file>. The imports folder
  # and the restore scratch folder are left out.
  def latest_local(company)
    root = ApplicationRecord.db_backup_root
    path = Dir.glob(root.join('*', company.to_s, '*').to_s)
              .select { |f| File.file?(f) && f.end_with?('.gz', '.sql') }
              .max_by { |f| File.mtime(f) }
    path && Backup.new(company: company, name: File.basename(path), at: File.mtime(path).in_time_zone,
                       size: File.size(path), path: path)
  end

  # --- checking a dump before anything is dropped ----------------------------

  # Raises ArgumentError unless the file is a non-empty SQL dump (plain or
  # gzipped). Reads only the start of it.
  def check_dump!(path)
    raise ArgumentError, 'The file is empty.' if File.size(path).zero?

    head = if gzip?(path)
             begin
               Zlib::GzipReader.open(path) { |gz| gz.read(256.kilobytes) }
             rescue Zlib::Error => e
               raise ArgumentError, "The .gz file could not be read (#{e.message})."
             end
           else
             File.open(path, 'rb') { |f| f.read(256.kilobytes) }
           end
    raise ArgumentError, 'The file is empty once unzipped.' if head.blank?

    text = head.dup.force_encoding('BINARY')
    unless text.match?(/CREATE TABLE|INSERT INTO|MySQL dump|MariaDB dump/i)
      raise ArgumentError, 'That does not look like a MySQL dump: no CREATE TABLE or INSERT INTO near the start.'
    end

    true
  end

  def gzip?(path)
    File.open(path, 'rb') { |f| f.read(2) } == "\x1F\x8B".b
  end
end
