class BdBackupsController < ApplicationController
  def index
    directory = ApplicationRecord.db_backup_root.to_s
    @db_backup_files = Dir.glob("#{directory}/**/#{RequestStore.store[:company_type]}/*").sort_by{ |f| File.ctime(f) }.reverse

    # directory = ApplicationRecord.db_backup_root.to_s+'/20211125'
    # puts "-----------------------------------------------------------------------------------"
    # all_db_configs   = Rails.configuration.database_configuration.select{|dbs| dbs.include?(Rails.env + '_')}
    # all_db_configs.each do |db_block, db_config|
      # company_name = db_block.split(Rails.env + '_')[1]
      # # puts company_name+' DB migration'
      # final_folder = File.join(directory+'/'+company_name)
      # final_file = ''
      # final_file_path = ''
      # Dir.children(final_folder).each do |file|
      #   final_file_path = final_folder+'/'+file
      #   final_file = file
      # end
      # @pos_setting=PosSetting.first
      # puts final_file
      # puts "================"
      # puts current_user.superAdmin.id
      # current_user.superAdmin.backup_files.attach(io: File.open(final_file_path), filename: final_file.to_s)
      # subject = "Today Backup of System #{Date.today}"
      # email = "abaid.awan@ucp.edu.pk"
      # require 'set'
      # # infile = open(final_file)
      # # gz = Zlib::GzipReader.new(infile)
      # gz = File.open(final_file){|f| f.read}
      # pdf=[[gz,'DbFile']]
      # ReportMailer.new_report_email_gz(pdf,subject,email,"").deliver
    # end
  end

  def import
    company_type = RequestStore.store[:company_type]
    tenant_env   = "#{Rails.env}_#{company_type}"

    begin
      db        = db_config_for(tenant_env)
      directory = ApplicationRecord.db_backup_root.to_s

      # Resolve the dump BEFORE anything destructive happens.
      #
      # This used to be `ls -t #{wildcard} | head -1` in backticks, with db:drop
      # running unconditionally straight afterwards. When the glob matched nothing
      # `file` was "", the restore piped an empty file, and the database was simply
      # gone - which is exactly how batha_munshion_development was emptied. It also
      # passed a params value straight to a shell.
      file = resolve_backup_file(directory, params[:backup_file], company_type)
      if file.nil?
        redirect_to bd_backups_path, alert: 'Backup file not found - nothing was changed.'
        return
      end
      if db['database'].blank?
        redirect_to bd_backups_path, alert: "No database configured for #{tenant_env} - nothing was changed."
        return
      end

      Rails.logger.info "-----file: #{file}"
      Rails.logger.info 'please wait........., this may take a minute or two...'

      system("bin/rails", "db:environment:set", "RAILS_ENV=#{tenant_env}")
      unless system({ 'RAILS_ENV' => tenant_env }, 'bin/rails', 'db:drop') &&
             system({ 'RAILS_ENV' => tenant_env }, 'bin/rails', 'db:create')
        redirect_to bd_backups_path, alert: 'Could not recreate the database - import aborted.'
        return
      end

      # Credentials are shell-escaped rather than interpolated raw. The host and
      # port come from the config -- 127.0.0.1 was hardcoded, which breaks as
      # soon as MySQL is not on the same box as the app.
      creds = "--host=#{Shellwords.escape((db['host'] || '127.0.0.1').to_s)} " \
              "--port=#{Shellwords.escape((db['port'] || 3306).to_s)} " \
              "-u#{Shellwords.escape(db['username'].to_s)} " \
              "-p#{Shellwords.escape(db['password'].to_s)} #{Shellwords.escape(db['database'].to_s)}"
      quoted = Shellwords.escape(file)
      restored = if file =~ /\.gz(ip)?$/
                   system("gunzip < #{quoted} | mysql #{creds}")
                 else
                   system("mysql #{creds} < #{quoted}")
                 end

      # Migrating on top of a failed restore is what turns one bad import into a
      # half-built schema with no data, so stop here instead.
      unless restored
        redirect_to bd_backups_path, alert: 'Restore failed - database is empty. Not migrating.'
        return
      end

      unless system({ 'RAILS_ENV' => tenant_env }, 'bin/rails', 'db:migrate')
        redirect_to bd_backups_path, alert: 'Data restored, but db:migrate failed - see the log.'
        return
      end

      # Sales and purchases in the old format, into the tables the app reads.
      # In this server's own environment: runner does not start in a company's.
      unless system({ 'RAILS_ENV' => Rails.env, 'DISABLE_SPRING' => '1' },
                    'bin/rails', 'runner', 'LegacyVoucherCopy.report_for(ARGV.first)', tenant_env)
        redirect_to bd_backups_path, alert: 'Database imported, but its old sales and purchases were not copied - see the log.'
        return
      end

      redirect_to bd_backups_path, notice: 'Database Imported!'
    rescue => e
      Rails.logger.info "-----file: #{e.inspect}"
      redirect_to bd_backups_path, alert: "Error: #{e.message}"
    end
  end

  def export
    company_name = RequestStore.store[:company_type]
    db_config    = db_config_for("#{Rails.env}_#{company_name}")

    if db_config['database'].blank?
      redirect_to bd_backups_path, alert: "No database configured for #{Rails.env}_#{company_name}."
      return
    end

    # Was a hand-rolled mysqldump hardcoding -h 127.0.0.1 with no password, into
    # a non-recursive mkdir chain that raised Errno::ENOENT whenever a parent
    # directory was missing. ApplicationRecord.dump_database! is the single
    # implementation.
    backup_file = ApplicationRecord.dump_database!(company_name, db_config)
    Rails.logger.info "backup_file------: #{backup_file}"
    redirect_to bd_backups_path, notice: 'Database Exported!'
  rescue => e
    Rails.logger.error "export failed: #{e.inspect}"
    redirect_to bd_backups_path, alert: "Export failed: #{e.message}"
  end

  def download
    company_name = RequestStore.store[:company_type]
    directory = ApplicationRecord.db_backup_root.to_s
    requested_path = File.expand_path(File.join(directory, params[:backup_file].to_s))
    backup_root = File.expand_path(directory)

    unless requested_path.start_with?(backup_root + File::SEPARATOR) &&
           requested_path.include?("/#{company_name}/") &&
           File.file?(requested_path)
      redirect_to bd_backups_path, notice: 'Backup file not found'
      return
    end

    send_file requested_path, filename: File.basename(requested_path), disposition: 'attachment'
  end

  private

  # Turn the submitted backup_file into a real path under the backup root, or nil.
  # Mirrors the containment checks #download already does: the resolved path must
  # sit inside shared/db_backup, belong to this company, and actually exist. Glob
  # metacharacters are handled by Dir.glob rather than a shell.
  def resolve_backup_file(directory, submitted, company_type)
    return nil if submitted.blank?

    root      = File.expand_path(directory)
    candidate = File.expand_path(File.join(directory, submitted.to_s))
    matches   = candidate.match?(/[*?\[]/) ? Dir.glob(candidate) : [candidate]

    matches.select { |p| File.file?(p) }
           .select { |p| File.expand_path(p).start_with?(root + File::SEPARATOR) }
           .select { |p| File.expand_path(p).include?("/#{company_type}/") }
           .max_by { |p| File.mtime(p) }
  end

  # config/database.yml uses YAML aliases (<<: *default), and the committed copy
  # also uses ERB for its credentials. The old `YAML.load(File.open(...))` here
  # handled neither: under Psych 4 (Ruby 3.1+) aliases are refused outright, so
  # this raised Psych::AliasesNotEnabled after the upgrade, and even with aliases
  # enabled it would have read ERB tags as literal strings.
  #
  # Rails has already parsed the same file with both enabled, so read it from
  # there. Keys are symbols in the configuration hash; callers here use strings.
  def db_config_for(env_key)
    ActiveRecord::Base.configurations
                      .configs_for(env_name: env_key)
                      .first
                      &.configuration_hash
                      &.stringify_keys || {}
  end
end
