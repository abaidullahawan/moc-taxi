# frozen_string_literal: true

require 'fileutils'
require 'json'

# Builds a new tenant company's database: System Operator > New company.
#
#   TenantProvisioner.start!('acme')   # from the web request: queues TenantProvisionJob
#   TenantProvisioner.new('acme').run  # the same build in the foreground
#                                      # (bin/rails runner; needs the status file)
#
# The build runs in Sidekiq, not in the request: it can outlast Cloudflare's
# 100s, and it has to point ActiveRecord at the new database, which is
# process-wide -- doing that inside Puma would retarget every other request in
# flight (see ApplicationRecord.set_connection). In Sidekiq, ActiveJobTenantLock
# keeps other database jobs off the process meanwhile, and #run puts the
# connection back when it is done.
#
# Why the structure is copied rather than built by replaying db/migrate from
# zero: 66 of the ~400 migrations load models to backfill data, and those
# models are today's, written against today's columns. Replayed on an empty
# database the run stops at the 188th migration (AddGuidInPurchaseSaleDetails:
# "Undeclared attribute type for enum 'deposit_type'"). So the tables and their
# schema_migrations rows come from the tenant that has applied the most of
# db/migrate, and then every migration that tenant has not run is run here --
# the new database ends up exactly as migrated as the code expects.
#
# Each step is recorded as it finishes and is safe to run again, so Retry
# resumes a failed build from the step that failed.
class TenantProvisioner
  STEPS = [
    %w[database Create the database],
    %w[structure Copy the table structure],
    %w[migrations Run pending migrations],
    %w[defaults Create the company defaults],
    %w[templates Load PDF, CSV and report templates],
    %w[activate Activate the company]
  ].map { |key, *label| [key, label.join(' ')] }.freeze

  # The per-tenant seeds the app ships, each idempotent (find_or_initialize_by).
  # templates_seed.rb runs last so it wins where the seeds overlap: it and
  # pdf_templates_seed.rb disagree on 38 templates, and live tenants (the
  # ews_production dump) match templates_seed. The two older seeds still
  # contribute what only they define (ten PDF templates, for one).
  SEED_FILES = %w[default_seed.rb pos_settings_seed.rb reports_seed.rb
                  csv_templates_seed.rb pdf_templates_seed.rb templates_seed.rb].freeze

  # How long a build may sit queued before the status page says no Sidekiq
  # worker seems to be taking it.
  WORKER_WAIT = 30.seconds

  class Error < StandardError; end

  # --- status ------------------------------------------------------------------

  # One JSON file per company under shared/tenant_provisioning, next to its
  # build log. A file rather than a table: a new central table would need a
  # migration, and here db:migrate runs that migration on every tenant.
  module Status
    module_function

    def dir
      ApplicationRecord.deploy_shared_root.join('tenant_provisioning').tap { |d| FileUtils.mkdir_p(d) }
    end

    def path(company_type)
      dir.join("#{company_type}.json")
    end

    def log_path(company_type)
      dir.join("#{company_type}.log")
    end

    def exists?(company_type)
      File.exist?(path(company_type))
    end

    def read(company_type)
      JSON.parse(File.read(path(company_type)))
    rescue Errno::ENOENT, JSON::ParserError
      nil
    end

    # Written to a temp file and renamed, so a reader never sees half a file.
    def write(company_type, data)
      tmp = dir.join(".#{company_type}.json.#{Process.pid}")
      File.write(tmp, JSON.pretty_generate(data))
      File.rename(tmp, path(company_type))
      data
    end

    def update(company_type, changes)
      write(company_type, (read(company_type) || {}).merge(changes.stringify_keys))
    end

    def log_tail(company_type, lines: 60)
      File.readlines(log_path(company_type)).last(lines).join
    rescue Errno::ENOENT
      ''
    end

    # A running build whose Sidekiq process is gone (restarted or killed
    # mid-build) -- it died without recording why. A queued build is never
    # stalled: it is waiting for a worker (see waiting_for_worker?).
    def stalled?(data)
      return false unless data && data['state'] == 'running'

      pid = data['pid'].to_i
      return false unless pid.positive?

      Process.kill(0, pid)
      false
    rescue Errno::ESRCH
      true
    rescue Errno::EPERM
      false
    end

    # Queued for longer than WORKER_WAIT: no worker is taking the `pdf` queue.
    def waiting_for_worker?(data)
      return false unless data && data['state'] == 'queued'

      queued_at = Time.zone.parse(data['queued_at'].to_s) rescue nil
      queued_at.present? && queued_at < WORKER_WAIT.ago
    end
  end

  # --- launching ---------------------------------------------------------------

  # Queues the build (and a retry, which resumes from the failed step).
  def self.start!(company_type)
    now = Time.current.iso8601
    Status.update(company_type, state: 'queued', error: nil, pid: nil, queued_at: now, updated_at: now)
    job = TenantProvisionJob.perform_later(company_type.to_s)
    Status.update(company_type, job_id: job.provider_job_id || job.job_id)
  end

  # True from New company until the build finishes (failed builds included).
  # Checked on every authenticated request (User#active_for_authentication?),
  # so the common case -- no build file for this company -- is one stat.
  def self.building?(company_type)
    return false if company_type.blank? || !company_type.to_s.match?(TenantRegistry::KEY_FORMAT)
    return false unless Status.exists?(company_type)

    Status.read(company_type)&.dig('state') != 'done'
  end

  # --- the build ---------------------------------------------------------------

  attr_reader :company_type

  def initialize(company_type)
    unless company_type.to_s.match?(TenantRegistry::KEY_FORMAT)
      raise Error, "Invalid company key #{company_type.inspect}"
    end

    @company_type = company_type.to_s
    @env_key  = TenantRegistry.env_key(@company_type)
    @database = TenantRegistry.database_name_for(@company_type)
  end

  def run
    with_build_log { with_connection_restored { build } }
  end

  private

  def build
    status = Status.read(company_type) or raise Error, "No provisioning record for #{company_type}"
    done   = Array(status['done_steps'])
    log "Provisioning #{company_type} (#{@database}) in pid #{Process.pid}"
    Status.update(company_type, state: 'running', pid: Process.pid, error: nil,
                                started_at: Time.current.iso8601, updated_at: Time.current.iso8601)

    STEPS.each do |key, label|
      next if done.include?(key)

      Status.update(company_type, step: key, updated_at: Time.current.iso8601)
      log "== #{label}"
      note = send("step_#{key}")
      done << key
      Status.update(company_type, done_steps: done, updated_at: Time.current.iso8601,
                                  notes: (Status.read(company_type)['notes'] || {}).merge(key => note.to_s))
    end

    Status.update(company_type, state: 'done', step: nil, finished_at: Time.current.iso8601,
                                updated_at: Time.current.iso8601)
    log "Done: #{company_type} is ready."
  rescue StandardError => e
    log "FAILED: #{e.class}: #{e.message}"
    log e.backtrace.first(15).join("\n") if e.backtrace
    Status.update(company_type, state: 'failed', error: "#{e.class}: #{e.message}".truncate(2000),
                                updated_at: Time.current.iso8601)
    raise
  end

  # Everything the build prints -- these log lines, migration output, the
  # seeds' puts -- goes to the company's own log, which the status page shows
  # on failure, rather than into Sidekiq's log. $stdout is process-wide, but
  # ActiveJobTenantLock keeps other database jobs off the process meanwhile.
  def with_build_log
    previous = $stdout
    File.open(Status.log_path(company_type), 'a') do |file|
      file.sync = true
      $stdout = file
      yield
    end
  ensure
    $stdout = previous
  end

  # Sidekiq is a long-lived process, so the next job must not find
  # ActiveRecord still pointed at the new database. ApplicationRecord is the
  # primary class and shares ActiveRecord::Base's pool, so restoring Base
  # restores both. The seeds also leave ConnectionSwitcher's memo of
  # database.yml names built from the narrowed list; it is cleared.
  def with_connection_restored
    previous = begin
      ActiveRecord::Base.connection_db_config
    rescue ActiveRecord::ConnectionNotEstablished
      nil
    end
    yield
  ensure
    ActiveRecord::Base.establish_connection(previous) if previous
    CrmToLeadsMigration::ConnectionSwitcher.instance_variable_set(:@database_env_names, nil)
  end

  def status
    Status.read(company_type) || {}
  end

  def log(message)
    puts "[#{Time.current.strftime('%H:%M:%S')}] #{message}"
  end

  # Raw SQL on the central connection (User pins it to Rails.env): the new
  # database is created on the same server as the central one.
  def central
    User.connection
  end

  def q(name)
    central.quote_table_name(name)
  end

  def tables_in(database)
    central.select_values(<<~SQL)
      SELECT table_name FROM information_schema.tables
      WHERE table_schema = #{central.quote(database)} AND table_type = 'BASE TABLE'
    SQL
  end

  def database_exists?(database)
    central.select_value(
      "SELECT 1 FROM information_schema.schemata WHERE schema_name = #{central.quote(database)}"
    ).present?
  end

  def step_database
    return "#{@database} already existed" if database_exists?(@database)

    central.execute("CREATE DATABASE #{q(@database)} CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci")
    "Created #{@database}"
  end

  # CREATE TABLE ... LIKE copies columns, indexes and table options, never
  # rows. Only schema_migrations and ar_internal_metadata rows are copied, so
  # the next step knows which migrations the structure already reflects.
  def step_structure
    source = reference_database
    tables = tables_in(source)
    raise Error, "Reference database #{source} has no tables" if tables.empty?

    existing = tables_in(@database)
    (tables - existing).each do |t|
      central.execute("CREATE TABLE #{q(@database)}.#{q(t)} LIKE #{q(source)}.#{q(t)}")
    end
    %w[schema_migrations ar_internal_metadata].each do |t|
      next unless tables.include?(t)

      central.execute("INSERT IGNORE INTO #{q(@database)}.#{q(t)} SELECT * FROM #{q(source)}.#{q(t)}")
    end
    log "   #{tables.size} tables from #{source}"
    Status.update(company_type, reference: source)
    "#{tables.size} tables copied from #{source}"
  end

  # The database of this environment that has applied the most of db/migrate
  # (ties: the first in database.yml order), on the same server as the central
  # database -- CREATE TABLE ... LIKE cannot reach across servers.
  def reference_database
    versions = migration_versions
    central_cfg = Rails.application.config.database_configuration.fetch(Rails.env)
    same_server = ->(cfg) { %w[host port socket].all? { |k| cfg[k].to_s == central_cfg[k].to_s } }

    candidates = Rails.application.config.database_configuration.filter_map do |name, cfg|
      next unless name == Rails.env || name.start_with?("#{Rails.env}_")
      next if name == @env_key || !cfg.is_a?(Hash) || cfg['database'].blank? || !same_server.call(cfg)

      applied = begin
        central.select_values("SELECT version FROM #{q(cfg['database'])}.schema_migrations")
      rescue ActiveRecord::StatementInvalid
        next
      end
      indexes = central.select_value(<<~SQL).to_i
        SELECT COUNT(DISTINCT table_name, index_name) FROM information_schema.statistics
        WHERE table_schema = #{central.quote(cfg['database'])}
      SQL
      [cfg['database'], (versions & applied).size, name == Rails.env ? 0 : 1, indexes]
    end
    raise Error, 'No tenant database to copy the structure from' if candidates.empty?

    # Most migrations applied first. On a tie, a tenant over the central
    # database, then the most indexes: the central development database
    # (pos_dev) records every migration yet lacks 15 created_at/deleted_at
    # indexes every tenant has, which a schema.rb re-dump once dropped.
    best = candidates.max_by { |_db, *score| score }
    log "   reference: #{best[0]} (#{best[1]}/#{versions.size} migrations applied, #{best[3]} indexes)"
    best[0]
  end

  def migration_versions
    Dir[Rails.root.join('db', 'migrate', '*.rb')].map { |f| File.basename(f)[/\A\d+/] }
  end

  # Every pending migration, against the new database only. Through the
  # connection's own migration context rather than db:migrate, which here
  # migrates every database.yml entry and re-dumps db/schema.rb.
  def step_migrations
    connect_tenant!
    context = ActiveRecord::Base.connection.migration_context
    pending = context.migrations.map(&:version) - context.get_all_versions
    log "   #{pending.size} pending"
    context.migrate
    "#{pending.size} migration#{'s' unless pending.size == 1} run"
  end

  # What db/seeds.rb has always created for a new company, with this
  # company's name and system type.
  def step_defaults
    connect_tenant!
    return 'Already present' if PosSetting.exists?

    data = status
    Country.find_or_create_by(title: 'Pakistan')
    City.find_or_create_by(title: 'Lahore')
    ItemType.find_or_create_by(title: 'Default', code: 'Default')
    ProductCategory.find_or_create_by(code: 'Default Category', title: 'Default Category')
    ExpenseType.find_or_create_by(title: 'Expense')
    cash = Account.find_by(title: 'Company Cash') || Account.create!(title: 'Company Cash')
    PosSetting.create!(account_id: cash.id, name: data['name'], display_name: data['name'],
                       sys_type: data['sys_type'], expiry_date: Date.current + 360)
    UserType.find_or_create_by(title: 'Normal')
    (1..4).each { |n| Department.find_or_create_by(code: "D#{n}", title: "D-#{n}") }
    "#{data['name']} (#{data['sys_type']})"
  end

  # Each seed file loops over every tenant of this environment by itself;
  # here it is shown only the new company's entry, so it seeds this database
  # and leaves every other company alone.
  def step_templates
    config = Rails.application.config
    only   = { @env_key => config.database_configuration.fetch(@env_key) }
    config.define_singleton_method(:database_configuration) { only }

    SEED_FILES.each do |file|
      log "   #{file}"
      load Rails.root.join('db', 'seed', 'pos', file).to_s
    end
    connect_tenant!
    "#{PdfTemplate.count} PDF templates, #{CsvTemplate.count} CSV templates, #{Report.count} reports"
  ensure
    if config&.singleton_class&.method_defined?(:database_configuration, false)
      config.singleton_class.send(:remove_method, :database_configuration)
    end
  end

  # The company was created inactive so its users could not sign in to a
  # half-built database (SubscriptionGate). Active with no end date leaves
  # access to the yearly expiry_date, as for every existing company.
  def step_activate
    Subscription.find_or_create_by!(company_type: company_type).update!(status: :active)

    data = status
    if data['add_to_switcher'] && (creator = User.find_by(id: data['created_by_id']))
      add_to_company_list(creator, data['name'])
    end
    'Subscription active'
  end

  def add_to_company_list(user, label)
    raw  = user.company_list
    list = raw.is_a?(String) ? (JSON.parse(raw) rescue []) : Array(raw)
    list = (JSON.parse(list) rescue []) if list.is_a?(String)
    list = [] unless list.is_a?(Array)
    return if list.any? { |pair| Array(pair)[1] == company_type }

    user.update_column(:company_list, (list + [[label, company_type]]).to_json)
    log "   added to #{user.email}'s company switcher"
  end

  def connect_tenant!
    ActiveRecord::Base.establish_connection(@env_key.to_sym)
    ApplicationRecord.establish_connection(@env_key.to_sym)
  end
end
