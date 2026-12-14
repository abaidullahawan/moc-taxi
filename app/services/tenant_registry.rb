# frozen_string_literal: true

# The database.yml side of a tenant company: its "#{Rails.env}_#{company_type}"
# entry, which every tenant lookup in the app resolves the company's database
# through (ApplicationRecord.set_connection, the rake tasks, the seeds).
#
# database.yml is read once at boot into ActiveRecord::Base.configurations, so
# an entry added while the app runs is invisible to every process until it
# restarts -- and set_connection does not fail for such a tenant, it silently
# serves it from the plain Rails.env database instead. register! appends the
# entry; refresh! reloads the configurations when the file has changed since
# this process last read it. set_connection calls refresh! before falling back,
# so a new company works in every Puma/Passenger process and in Sidekiq without
# a restart.
#
# database.yml is git-ignored in development and a Capistrano linked file in
# production (shared/config/database.yml), so the entry survives deploys. It is
# appended in place rather than rewritten: rewriting would drop the comments,
# and an atomic rename would replace the shared symlink with a plain file.
module TenantRegistry
  class Error < StandardError; end

  # A company key ends up in a database name, a database.yml key, a file name
  # and users.company_type, so it is held to a plain lowercase identifier.
  KEY_FORMAT = /\A[a-z][a-z0-9_]{1,29}\z/
  RESERVED   = %w[default default_prod test development production staging].freeze

  MUTEX = Mutex.new

  module_function

  def env_key(company_type)
    "#{Rails.env}_#{company_type}"
  end

  # Tenant databases are named "<company>_<env>" (atom_production,
  # ews_development), which is also what the company picker's sys_type lookup
  # in ApplicationController assumes.
  def database_name_for(company_type)
    "#{company_type}_#{Rails.env}"
  end

  def config_path
    Rails.root.join('config', 'database.yml')
  end

  # Read from the file, not from ActiveRecord::Base.configurations, so an entry
  # another process just added counts.
  def registered?(company_type)
    Rails.application.config.database_configuration.key?(env_key(company_type))
  end

  # Appends the company's entry, built on the same `<<: *anchor` as the plain
  # Rails.env entry so it inherits that connection's host and credentials.
  # Rolls the file back if the result does not parse to the expected database.
  def register!(company_type, created_by: nil)
    raise Error, "Invalid company key #{company_type.inspect}" unless company_type.to_s.match?(KEY_FORMAT)

    key      = env_key(company_type)
    database = database_name_for(company_type)

    File.open(config_path, 'r+') do |file|
      file.flock(File::LOCK_EX)
      original = file.read
      raise Error, "#{key} is already in config/database.yml" if registered?(company_type)

      anchor = base_anchor(original) or
        raise Error, "Could not find the `<<: *anchor` line of the #{Rails.env} entry in config/database.yml"

      file.write("\n") unless original.end_with?("\n")
      file.write(<<~YAML)

        # Added by New company#{" (#{created_by})" if created_by.present?} on #{Date.current}.
        #{key}:
          <<: *#{anchor}
          database: #{database}
      YAML
      file.flush

      begin
        resolved = Rails.application.config.database_configuration[key]
        unless resolved && resolved['database'] == database && resolved['adapter'].present?
          raise Error, "config/database.yml did not resolve #{key} to #{database} after the append"
        end
      rescue StandardError
        file.truncate(original.bytesize)
        raise
      end
    end

    refresh!(force: true)
  end

  # The company's database.yml entry (resolved), or nil when it has none.
  def entry(company_type)
    cfg = Rails.application.config.database_configuration[env_key(company_type)]
    cfg.is_a?(Hash) ? cfg : nil
  end

  # The database the company's entry points at. Not always "<key>_<env>":
  # restored tenants point wherever the dump was loaded (coldstorage ->
  # pos_restore), and System Operator > Manage company can repoint one.
  def database_for(company_type)
    entry(company_type)&.dig('database').presence
  end

  def central_database
    Rails.application.config.database_configuration.fetch(Rails.env)['database']
  end

  # Every database.yml entry (any environment) that uses this database.
  def entries_using(database)
    Rails.application.config.database_configuration.filter_map do |name, cfg|
      name if cfg.is_a?(Hash) && cfg['database'].to_s == database.to_s
    end
  end

  # Every central-database table that names a company by its key. Renaming a
  # company rewrites these; deleting one removes its rows. Tenant databases
  # carry copies of these tables too, but their models are pinned to the
  # central connection, so the copies are never read.
  CENTRAL_KEY_COLUMNS = {
    'users' => 'company_type', 'subscriptions' => 'company_type',
    'complaints' => 'company_type', 'db_backup_files' => 'company_type',
    'api_tokens' => 'company', 'facebook_accounts' => 'company',
    'google_accounts' => 'company', 'lead_flows' => 'company', 'lead_flow_runs' => 'company'
  }.freeze

  # Renames the company's entry and/or points it at another database, in
  # place. Every other entry must resolve exactly as before, or the file is
  # rolled back.
  def update_entry!(company_type, new_key: nil, database: nil)
    old_env = env_key(company_type)
    new_env = env_key(new_key.presence || company_type)
    raise Error, "#{old_env} is not in config/database.yml" unless entry(company_type)
    raise Error, "#{new_env} is already in config/database.yml" if new_env != old_env && entry(new_key)

    database = database.presence || database_for(company_type)
    rewrite_config!(expect: lambda { |before, after|
      after[new_env].is_a?(Hash) && after[new_env]['database'] == database &&
        (new_env == old_env || !after.key?(old_env)) &&
        before.except(old_env, new_env) == after.except(old_env, new_env)
    }) do |text|
      block = entry_block(text, old_env) or raise Error, "Could not find the #{old_env}: block in config/database.yml"
      edited = block.sub(/\A#{Regexp.escape(old_env)}:/, "#{new_env}:")
      edited = edited.sub(/^([ \t]+database:[ \t]*).*$/) { "#{Regexp.last_match(1)}#{database}" }
      raise Error, "The #{old_env}: block has no database: line" unless edited.match?(/^[ \t]+database:[ \t]*#{Regexp.escape(database)}$/)

      text.sub(block) { edited }
    end
  end

  # Removes the company's entry and the comment lines directly above it.
  def unregister!(company_type)
    key = env_key(company_type)
    return false unless Rails.application.config.database_configuration.key?(key)

    rewrite_config!(expect: ->(before, after) { !after.key?(key) && before.except(key) == after }) do |text|
      block = entry_block(text, key, with_comments: true) or
        raise Error, "Could not find the #{key}: block in config/database.yml"
      # The block took its trailing blank lines with it. Only the join is
      # tidied -- one blank line between its neighbours, one newline at the
      # end of the file; the rest of the file keeps its spacing.
      start = text.index(block)
      head  = text[0...start]
      tail  = text[(start + block.length)..]
      if tail.empty?
        head.sub(/\n*\z/, "\n")
      elsif head.empty?
        tail
      else
        head.sub(/\n*\z/, "\n\n") + tail
      end
    end
  end

  # "<key>:" through its indented lines (and the blank lines after them).
  def entry_block(text, key, with_comments: false)
    comments = with_comments ? '(?:^[ \t]*#.*\n)*' : ''
    text[/#{comments}^#{Regexp.escape(key)}:[ \t]*\n(?:[ \t]+\S.*\n|[ \t]*\n)*/]
  end

  # Rewrites database.yml in place (it is a symlinked shared file in
  # production, so no rename), under the same lock register! takes. A copy of
  # the previous file is kept next to the provisioning status files. `expect`
  # gets the parsed configurations before and after; anything but true puts
  # the original text back.
  def rewrite_config!(expect:)
    File.open(config_path, 'r+') do |file|
      file.flock(File::LOCK_EX)
      original = file.read
      before   = Rails.application.config.database_configuration
      updated  = yield(original.dup)
      raise Error, 'config/database.yml would not change' if updated == original

      backup = TenantProvisioner::Status.dir.join("database.yml.#{Time.current.strftime('%Y%m%d%H%M%S')}.bak")
      File.write(backup, original)

      write_in_place(file, updated)
      begin
        after = Rails.application.config.database_configuration
        raise Error, 'config/database.yml did not parse as expected after the edit' unless expect.call(before, after)
      rescue StandardError
        write_in_place(file, original)
        raise
      end
    end
    refresh!(force: true)
  end

  def write_in_place(file, text)
    file.rewind
    file.write(text)
    file.flush
    file.truncate(text.bytesize)
  end

  # Reloads ActiveRecord's database configurations when database.yml has
  # changed since this process last loaded them. Cheap when nothing changed
  # (one stat), so set_connection can call it on its fallback path.
  def refresh!(force: false)
    mtime = File.mtime(config_path)
    return false if !force && @loaded_mtime == mtime

    MUTEX.synchronize do
      ActiveRecord::Base.configurations = Rails.application.config.database_configuration
      # Memoised list of database.yml names behind TenantDatabases and
      # TenantConnection; without this a Sidekiq job for the new company
      # raises "Unknown database env" until the worker restarts.
      CrmToLeadsMigration::ConnectionSwitcher.instance_variable_set(:@database_env_names, nil)
      @loaded_mtime = mtime
    end
    true
  end

  # The merge key of the `<env>:` entry, e.g. "default" or "default_prod".
  def base_anchor(yaml_text)
    block = yaml_text[/^#{Regexp.escape(Rails.env)}:[ \t]*\n((?:[ \t]+\S.*\n|[ \t]*\n)*)/, 1]
    block && block[/^\s*<<:\s*\*([\w-]+)/, 1]
  end
end
