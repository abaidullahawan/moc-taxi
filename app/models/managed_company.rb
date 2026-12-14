# frozen_string_literal: true

# System Operator > Manage company: edits an existing tenant company.
# Developer only (SystemOperator::CompaniesController).
#
# A company is spread over three places, and this form edits all of them:
#   * config/database.yml -- its "<env>_<key>" entry and the database it names
#     (TenantRegistry);
#   * the central database -- its key in users.company_type, subscriptions and
#     the other TenantRegistry::CENTRAL_KEY_COLUMNS, its owner's login, and the
#     company switcher lists;
#   * its own database -- the name and system type in pos_settings.
#
# The tenant database is read and written with qualified SQL on the central
# connection (`db`.pos_settings), never by pointing ActiveRecord at it: that
# would retarget every other request this process is serving (see
# ApplicationRecord.set_connection).
class ManagedCompany
  include ActiveModel::Model
  include ActiveModel::Attributes

  DATABASE_FORMAT = /\A[a-z][a-z0-9_]{0,63}\z/
  DATABASE_MODES  = %w[rename repoint].freeze

  attribute :name, :string
  attribute :display_name, :string
  attribute :sys_type, :string
  attribute :company_type, :string
  attribute :database, :string
  attribute :database_mode, :string, default: 'rename'
  attribute :owner_name, :string
  attribute :owner_user_name, :string
  attribute :owner_email, :string
  attribute :owner_password, :string

  attr_reader :key, :current_database, :owner, :pos_setting, :changes_made

  HUMAN_NAMES = { 'company_type' => 'Company key', 'sys_type' => 'System type', 'database' => 'Database name',
                  'owner_user_name' => 'Owner username', 'owner_email' => 'Owner email',
                  'owner_password' => 'Owner password', 'owner_name' => 'Owner name' }.freeze

  def self.human_attribute_name(attribute, options = {})
    HUMAN_NAMES[attribute.to_s] || super
  end

  # A company is anything with a database.yml entry, or users / a
  # subscription under its key (a company whose entry was lost still shows on
  # the Subscriptions page and has to be manageable from there).
  def self.find(key)
    key = key.to_s
    raise ActiveRecord::RecordNotFound, "Invalid company key #{key.inspect}" unless key.match?(TenantRegistry::KEY_FORMAT)

    known = TenantRegistry.entry(key) || User.with_deleted.exists?(company_type: key) ||
            Subscription.exists?(company_type: key)
    raise ActiveRecord::RecordNotFound, "No company #{key}" unless known

    new.tap { |c| c.send(:load!, key) }
  end

  def persisted? = true
  def to_param = key

  def registered? = TenantRegistry.entry(key).present?

  def database_exists?
    current_database.present? && self.class.database_exists?(current_database)
  end

  # The database is someone else's too: the central one, or another entry's.
  def database_shared?
    return false if current_database.blank?

    current_database == TenantRegistry.central_database ||
      (TenantRegistry.entries_using(current_database) - [TenantRegistry.env_key(key)]).any?
  end

  def user_count = User.with_deleted.where(company_type: key).count

  def subscription = Subscription.find_by(company_type: key)

  # Tables and on-disk size, for the page.
  def database_stats
    return nil unless database_exists?

    row = central.select_one(<<~SQL)
      SELECT COUNT(*) AS tables, COALESCE(SUM(data_length + index_length), 0) AS bytes
      FROM information_schema.tables WHERE table_schema = #{central.quote(current_database)}
    SQL
    { tables: row['tables'].to_i, bytes: row['bytes'].to_i }
  end

  validates :company_type, presence: true, format: { with: TenantRegistry::KEY_FORMAT, allow_blank: true,
                                                     message: 'must start with a letter and use only lowercase letters, digits and _ (2–30 characters)' }
  validates :database, format: { with: DATABASE_FORMAT, allow_blank: true,
                                 message: 'must start with a letter and use only lowercase letters, digits and _' }
  validates :database_mode, inclusion: { in: DATABASE_MODES }
  validates :name, presence: true, length: { maximum: 100 }, if: -> { pos_setting }
  validates :sys_type, inclusion: { in: ->(_) { PosSetting.sys_types.keys } }, if: -> { pos_setting }
  validate :key_change_allowed
  validate :database_change_allowed
  validate :owner_valid

  def company_type=(value)
    super(value.to_s.strip.downcase.presence)
  end

  def database=(value)
    super(value.to_s.strip.downcase.presence)
  end

  def owner_email=(value)
    super(value.to_s.strip.presence)
  end

  def owner_user_name=(value)
    super(value.to_s.strip.presence)
  end

  def key_changed? = company_type.present? && company_type != key
  def database_changed? = registered? && database.present? && database != current_database

  # Applies every change. Each step that touches something outside the
  # central transaction registers an undo, run in reverse if a later step
  # fails, so a failed save leaves the company as it was.
  def update(params)
    assign_attributes(params)
    return false unless valid?

    @changes_made = []
    undo = []
    begin
      move_database!(undo) if database_changed? && database_mode == 'rename'
      update_registry!(undo) if registered? && (key_changed? || database_changed?)
      rename_key_in_central!(undo) if key_changed?
      # Repointed at another database: its own pos_settings stand.
      update_pos_setting!(undo) unless database_changed? && database_mode == 'repoint'
      update_owner!
      drop_emptied_database!
    rescue StandardError => e
      undo.reverse_each do |step|
        step.call
      rescue StandardError => undo_error
        Rails.logger.error("[ManagedCompany] undo failed for #{key}: #{undo_error.message}")
      end
      errors.add(:base, "Nothing was changed: #{e.message}")
      Rails.logger.error("[ManagedCompany] update of #{key} failed: #{e.class}: #{e.message}")
      return false
    end

    [key, company_type].uniq.each { |k| Rails.cache.delete("company_sys_type/#{k}") }
    true
  end

  def self.database_exists?(database)
    conn = User.connection
    conn.select_value("SELECT 1 FROM information_schema.schemata WHERE schema_name = #{conn.quote(database)}").present?
  end

  def self.tables_in(database)
    conn = User.connection
    conn.select_values(<<~SQL)
      SELECT table_name FROM information_schema.tables
      WHERE table_schema = #{conn.quote(database)} AND table_type = 'BASE TABLE'
    SQL
  end

  private

  def central = User.connection
  def q(name) = central.quote_table_name(name)

  def load!(key)
    @key = key
    @current_database = TenantRegistry.database_for(key)
    @owner = User.where(company_type: key).where('roles_mask & ? > 0', User.mask_for(:super_admin)).order(:id).first
    @pos_setting = read_pos_setting

    self.company_type  = key
    self.database      = current_database
    self.name          = pos_setting&.dig('name')
    self.display_name  = pos_setting&.dig('display_name')
    self.sys_type      = PosSetting.sys_types.key(pos_setting&.dig('sys_type').to_i) if pos_setting
    if owner
      self.owner_name      = owner.name
      self.owner_user_name = owner.user_name
      self.owner_email     = owner.email
    end
  end

  # The row the app reads (PosSetting.first).
  def read_pos_setting
    return nil unless database_exists?

    central.select_one("SELECT id, name, display_name, sys_type FROM #{q(current_database)}.pos_settings ORDER BY id LIMIT 1")
  rescue ActiveRecord::StatementInvalid
    nil
  end

  # --- validation --------------------------------------------------------------

  def key_change_allowed
    return unless key_changed? && !errors.include?(:company_type)

    if TenantRegistry::RESERVED.include?(company_type)
      errors.add(:company_type, 'is reserved')
    elsif TenantRegistry.entry(company_type)
      errors.add(:company_type, "already has a #{TenantRegistry.env_key(company_type)} entry in config/database.yml")
    elsif User.with_deleted.exists?(company_type: company_type) || Subscription.exists?(company_type: company_type)
      errors.add(:company_type, 'is already used by another company')
    elsif TenantProvisioner::Status.exists?(company_type)
      errors.add(:company_type, 'has a New company build record already')
    end
  end

  def database_change_allowed
    return unless database_changed? && !errors.include?(:database)

    if database == TenantRegistry.central_database || TenantRegistry.entries_using(database).any?
      errors.add(:database, "#{database} belongs to another database.yml entry")
    elsif database_mode == 'repoint'
      errors.add(:database, "#{database} does not exist on the database server") unless self.class.database_exists?(database)
    elsif !database_exists?
      errors.add(:database, "cannot be renamed: #{current_database} does not exist. Choose \"Point at an existing database\" instead")
    elsif database_shared?
      errors.add(:database, "cannot be renamed: #{current_database} is shared with another entry")
    elsif self.class.database_exists?(database) && self.class.tables_in(database).any?
      errors.add(:database, "#{database} already exists and has tables. Choose \"Point at an existing database\" to use it")
    end
  end

  def owner_valid
    return unless owner

    owner.assign_attributes(name: owner_name, user_name: owner_user_name, email: owner_email)
    if owner_password.present?
      owner.password = owner_password
      owner.password_confirmation = owner_password
    end
    errors.add(:owner_name, "can't be blank") if owner_name.blank?
    errors.add(:owner_user_name, "can't be blank") if owner_user_name.blank?
    errors.add(:owner_email, "can't be blank") if owner_email.blank?
    errors.add(:owner_email, 'is invalid') if owner_email.present? && !owner_email.match?(URI::MailTo::EMAIL_REGEXP)
    errors.add(:owner_password, 'must be 6 to 128 characters') if owner_password.present? && !owner_password.length.between?(6, 128)
    if owner_email.present? && User.with_deleted.where.not(id: owner.id).where('LOWER(email) = ?', owner_email.downcase).exists?
      errors.add(:owner_email, 'is already used by another account')
    end
    if owner_user_name.present? && User.with_deleted.where.not(id: owner.id).exists?(user_name: owner_user_name)
      errors.add(:owner_user_name, 'is already used by another account')
    end
    return if errors.any? || owner.valid?

    owner.errors.full_messages.each { |m| errors.add(:base, "Owner: #{m}") }
  end

  # --- the steps -------------------------------------------------------------------

  # MySQL has no RENAME DATABASE. RENAME TABLE across schemas moves each table
  # (a metadata change, not a copy) and does all of them atomically in one
  # statement. The old database is dropped only once it is empty.
  def move_database!(undo)
    from = current_database
    to   = database
    tables = self.class.tables_in(from)
    charset = central.select_one(<<~SQL)
      SELECT default_character_set_name AS cs, default_collation_name AS co
      FROM information_schema.schemata WHERE schema_name = #{central.quote(from)}
    SQL

    created = !self.class.database_exists?(to)
    central.execute("CREATE DATABASE #{q(to)} CHARACTER SET #{charset['cs']} COLLATE #{charset['co']}") if created
    undo << -> { central.execute("DROP DATABASE IF EXISTS #{q(to)}") if created && self.class.tables_in(to).empty? }

    if tables.any?
      central.execute("RENAME TABLE #{tables.map { |t| "#{q(from)}.#{q(t)} TO #{q(to)}.#{q(t)}" }.join(', ')}")
      undo << lambda {
        central.execute("CREATE DATABASE IF NOT EXISTS #{q(from)} CHARACTER SET #{charset['cs']} COLLATE #{charset['co']}")
        central.execute("RENAME TABLE #{tables.map { |t| "#{q(to)}.#{q(t)} TO #{q(from)}.#{q(t)}" }.join(', ')}")
      }
    end
    @changes_made << "moved #{tables.size} tables from #{from} to #{to}"
    @drop_after = from
  end

  def update_registry!(undo)
    old_db = current_database
    TenantRegistry.update_entry!(key, new_key: (company_type if key_changed?), database: database)
    undo << -> { TenantRegistry.update_entry!(company_type, new_key: (key if key_changed?), database: old_db) }
    @changes_made << "database.yml now #{TenantRegistry.env_key(company_type)} → #{database}"
    @current_database = database
  end

  # One transaction on the central connection for every key column plus the
  # switcher lists. The models (Subscription, ApiToken, ...) each hold their
  # own pool, so this is plain SQL on one connection rather than model calls.
  def rename_key_in_central!(undo)
    rename_key_rows!(key, company_type)
    undo << -> { rename_key_rows!(company_type, key) }
    rename_status_files!(key, company_type)
    undo << -> { rename_status_files!(company_type, key) }
    @changes_made << "key #{key} → #{company_type}"
  end

  def rename_key_rows!(from, to)
    central.transaction do
      TenantRegistry::CENTRAL_KEY_COLUMNS.each do |table, column|
        next unless central.table_exists?(table)

        central.update("UPDATE #{q(table)} SET #{q(column)} = #{central.quote(to)} " \
                       "WHERE #{q(column)} = #{central.quote(from)}")
      end
      CompanyList.each_containing(central, from) do |list|
        list.map { |label, value| [label, value == from ? to : value] }
      end
    end
  end

  def rename_status_files!(from, to)
    return unless TenantProvisioner::Status.exists?(from)

    data = TenantProvisioner::Status.read(from) || {}
    TenantProvisioner::Status.write(to, data.merge('company_type' => to,
                                                   'database' => TenantRegistry.database_for(to) || data['database']))
    FileUtils.rm_f(TenantProvisioner::Status.path(from))
    log = TenantProvisioner::Status.log_path(from)
    File.rename(log, TenantProvisioner::Status.log_path(to)) if File.exist?(log)
  end

  # sys_type goes on every row so PosSetting.first and the company picker's
  # ORDER BY id DESC lookup agree. updated_at moves so the sidebar cache
  # (keyed on it) is rebuilt.
  def update_pos_setting!(undo)
    return unless pos_setting

    db  = q(current_database)
    id  = pos_setting['id'].to_i
    now = central.quote(Time.current.utc.to_fs(:db))
    if name != pos_setting['name'] || display_name.to_s != pos_setting['display_name'].to_s
      central.update("UPDATE #{db}.pos_settings SET name = #{central.quote(name)}, " \
                     "display_name = #{central.quote(display_name.presence || name)}, updated_at = #{now} " \
                     "WHERE id = #{id}")
      undo << lambda {
        central.update("UPDATE #{db}.pos_settings SET name = #{central.quote(pos_setting['name'])}, " \
                       "display_name = #{central.quote(pos_setting['display_name'])} WHERE id = #{id}")
      }
      @changes_made << 'company name'
    end
    wanted = PosSetting.sys_types.fetch(sys_type)
    return if wanted == pos_setting['sys_type'].to_i

    central.update("UPDATE #{db}.pos_settings SET sys_type = #{wanted}, updated_at = #{now}")
    undo << -> { central.update("UPDATE #{db}.pos_settings SET sys_type = #{pos_setting['sys_type'].to_i}") }
    @changes_made << "system type #{sys_type}"
  end

  # Last, so every undo above still has the old database to move tables back
  # into. Only an empty database is dropped (no views, triggers or routines
  # live in tenant databases; RENAME TABLE moved every base table).
  def drop_emptied_database!
    return unless @drop_after && self.class.tables_in(@drop_after).empty?

    central.execute("DROP DATABASE #{q(@drop_after)}")
  end

  def update_owner!
    return unless owner&.changed?

    changed = owner.changed - %w[encrypted_password updated_at]
    changed << 'password' if owner_password.present?
    owner.save!
    @changes_made << "owner #{changed.map(&:humanize).join(', ').downcase}"
  end
end
