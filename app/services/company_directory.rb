# frozen_string_literal: true

# Developer Tools > Company Management: one row per tenant company.
#
# A company is known from any of three places, and the list is their union so
# that a broken company (an entry with no users, users with no entry, a build
# that failed) still shows up and can be managed or deleted:
#   * a "<env>_<key>" entry in config/database.yml,
#   * users.company_type,
#   * a Subscription.
#
# Tenant databases are read with qualified SQL on the central connection
# (`db`.pos_settings), never by switching ActiveRecord to them -- see
# ManagedCompany. Sizes come from one information_schema query for all of them.
class CompanyDirectory
  Row = Struct.new(:key, :name, :sys_type, :database, :database_state, :tables, :bytes,
                   :users, :owner, :subscription, :build_state, keyword_init: true) do
    # Something needs a developer's attention.
    def problem
      return 'No database.yml entry' if database.blank?
      return 'Database missing' if database_state == :missing
      return "Build #{build_state}" if build_state && build_state != 'done'
      return 'No users' if users.zero?

      nil
    end
  end

  def self.rows(query: nil)
    new.rows(query: query)
  end

  def rows(query: nil)
    list = keys.map { |key| row_for(key) }
    if (q = query.to_s.strip.downcase).present?
      list.select! do |r|
        [r.key, r.name, r.database, r.owner&.email, r.owner&.name, r.sys_type].compact.any? { |v| v.to_s.downcase.include?(q) }
      end
    end
    list.sort_by { |r| [r.problem ? 0 : 1, r.key] }
  end

  private

  def conn = User.connection

  def keys
    prefix = "#{Rails.env}_"
    from_yml = Rails.application.config.database_configuration.keys
                    .select { |k| k.start_with?(prefix) }.map { |k| k.delete_prefix(prefix) }
    from_users = users_by_company.keys
    from_subs  = subscriptions.keys
    (from_yml + from_users + from_subs).uniq.select { |k| k.match?(TenantRegistry::KEY_FORMAT) }
  end

  def row_for(key)
    database = TenantRegistry.database_for(key)
    size = database && sizes[database]
    setting = size && pos_setting(database)
    Row.new(
      key: key,
      name: setting&.dig('name').presence,
      sys_type: setting && PosSetting.sys_types.key(setting['sys_type'].to_i),
      database: database,
      database_state: database.nil? ? nil : (size ? :ok : :missing),
      tables: size&.dig(:tables), bytes: size&.dig(:bytes),
      users: users_by_company.fetch(key, 0),
      owner: owners[key],
      subscription: subscriptions[key],
      build_state: TenantProvisioner::Status.read(key)&.dig('state')
    )
  end

  def users_by_company
    @users_by_company ||= User.where.not(company_type: [nil, '']).group(:company_type).count
  end

  # The first super admin of each company.
  def owners
    @owners ||= User.where.not(company_type: [nil, ''])
                    .where('roles_mask & ? > 0', User.mask_for(:super_admin))
                    .order(:id).to_a.group_by(&:company_type).transform_values(&:first)
  end

  def subscriptions
    @subscriptions ||= Subscription.all.index_by(&:company_type)
  end

  # database => { tables:, bytes: } for every schema on the server.
  def sizes
    @sizes ||= conn.select_rows(<<~SQL).to_h { |db, n, b| [db, { tables: n.to_i, bytes: b.to_i }] }
      SELECT s.schema_name, COUNT(t.table_name), COALESCE(SUM(t.data_length + t.index_length), 0)
      FROM information_schema.schemata s
      LEFT JOIN information_schema.tables t ON t.table_schema = s.schema_name
      GROUP BY s.schema_name
    SQL
  end

  def pos_setting(database)
    return nil unless database.match?(/\A\w+\z/)

    conn.select_one("SELECT name, sys_type FROM #{conn.quote_table_name(database)}.pos_settings ORDER BY id LIMIT 1")
  rescue ActiveRecord::StatementInvalid
    nil
  end
end
