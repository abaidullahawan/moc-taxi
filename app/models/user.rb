class User < ApplicationRecord
  acts_as_paranoid
  establish_connection "#{Rails.env}".to_sym
  # Include default devise modules. Others available are:
  # :confirmable, :lockable, :timeoutable, :trackable and :omniauthable
  # :trackable writes sign_in_count, current_sign_in_at and last_sign_in_at on
  # each login. It was listed in the comment above as "available" but never
  # enabled, while the users listing has columns for Status ("Never signed in")
  # and Last sign-in that read exactly those fields -- so every account showed 0
  # / "—" no matter how often it signed in. The columns already exist on the
  # table (sign_in_count, current_sign_in_at, last_sign_in_at), so no migration
  # is needed; the IP columns Devise also supports are absent and not required.
  devise :database_authenticatable, :registerable,
         :recoverable, :rememberable, :validatable,
         :timeoutable, :trackable
	has_many :user_permissions
  # Permissions go only on a hard delete (really_destroy!), not on archive, so a
  # restored user comes back with them. Not `dependent: :destroy`: paranoia runs
  # that on a soft delete too, and UserPermission is not paranoid, so archiving
  # would wipe them for good. Without this, hard deletes orphaned the rows.
  after_real_destroy { UserPermission.where(user_id: id).delete_all }
  has_one :user_ability, dependent: :destroy
  has_many :admins, -> (object) {
    where("roles_mask = ?", mask_no("admin"))
  }, class_name: :User, foreign_key: :created_by_id

	accepts_nested_attributes_for :user_permissions

  # Run these AFTER the users row commits, not inside the create transaction.
  # UserAbility/UserPermission use their own DB connection (establish_connection),
  # so inserting those child rows while the parent users row is still uncommitted
  # makes the child connection wait on a FK shared-lock that the parent connection
  # holds exclusively — a self-deadlock (50s lock-wait timeout, then rollback).
  # after_commit creates them once the parent row is visible to the other connection.
  after_commit :create_user_ability,    on: :create
  after_commit :create_user_permission, on: :create
  validate :created_by_not_in_own_tree, if: :will_save_change_to_created_by_id?
  # has_many_attached :backup_files
  # validates :name, presence: true, uniqueness: { case_sensitive: false }
  has_many :accounts
  include RoleModel
  # Declare the valid roles. Do not change the order if you add more roles later, always append them
  # at the end! To remove roles, don't forget to re-assign all roles as they're position dependent.
  roles :developer, :super_admin, :admin, :staff, :salesman, :editor, :visitor, :team_member, :system_operator
  # No `user_roles` column exists on the tenant databases (only the base one has
  # it). Like dealer_roles below, this enum is never a persisted attribute - it is
  # read solely as a constant map to build the roles_mask select in the user forms
  # (`f.select :roles_mask, User.user_roles.map { ... }`). Real authorisation is
  # role_model's `roles_mask` via the `roles ...` line above, untouched by this.
  # Rails 7.1 requires an explicit attribute type for column-less enums.
  attribute :user_roles, :integer
  enum user_roles: { super_admin: 2,admin: 4, staff: 8, salesman: 16, editor: 32, visitor: 64, team_member: 128, system_operator: 256 }
  # No `dealer_roles` column exists - this enum is only read as a constant map by
  # the user forms (User.dealer_roles). Rails 7.1 requires an explicit attribute
  # type for column-less enums, where 6.1 silently allowed them.
  attribute :dealer_roles, :integer
  enum dealer_roles: { adminrole: 4, managerrole: 8, agentrole: 16 }
  has_paper_trail ignore: [:updated_at]
  has_many :follow_ups, foreign_key: 'created_by', primary_key: 'id'
  has_many :notes, foreign_key: 'created_by', primary_key: 'id'
  has_many :sticky_notes
  belongs_to :manager, class_name: 'User', optional: true, foreign_key: 'manager_id'
  has_many :team_members, class_name: 'User', foreign_key: 'manager_id', dependent: :nullify
  has_many :contracts, class_name: 'Contract', as: :contractable, dependent: :destroy
  has_many :contracts_as_party_b, class_name: 'Contract', as: :party_b, dependent: :destroy

  def self.mask_no(rol)
    User.mask_for rol
  end

  # Devise: refuse sign-in while this user's company is still being built from
  # System Operator > New company. Its database.yml entry exists from the
  # start, so without this the owner's session pointed at a database with no
  # tables yet and every request 500'd.
  def active_for_authentication?
    super && !TenantProvisioner.building?(company_type)
  end

  def inactive_message
    TenantProvisioner.building?(company_type) ? :company_provisioning : super
  end

  def developer?
    has_role?(:developer)
  end

  def editor?
    has_role?(:editor)
  end

  def visitor?
    has_role?(:visitor)
  end

  def staff?
    has_role?(:staff)
  end

  def salesman?
    has_role?(:salesman)
  end

  def admin?
    has_role?(:admin)
  end

  def system_operator?
    has_role?(:system_operator)
  end

  # System Operator is a platform role with super-admin-level access: treating it
  # as super_admin grants super_admin_rules (can :manage, :all) in Ability and
  # full-CRUD permissions, and passes every super_admin? gate.
  def super_admin?
    has_role?(:super_admin) || has_role?(:system_operator)
  end

  def team_member?
    has_role?(:team_member)
  end

  def self.find_for_database_authentication(conditions={})
    find_by(user_name: conditions[:email]) || find_by(email: conditions[:email])
  end

  def generate_authentication_token!
    loop do
      token = SecureRandom.hex(32)
      break update_column(:authentication_token, token) unless User.exists?(authentication_token: token)
    end
    authentication_token
  end

  def create_user_ability
    unless user_ability.present?
      userAbility = build_user_ability
      userAbility.save
    end
  end

  # Every module a user gets a permission row for. The list named some modules
  # twice (sale_returns, pdf_templates, reports), and each duplicate became a
  # second row the access check could read instead of the one the users
  # screen had just changed (ApplicationController#module_permission_for).
  PERMISSION_MODULES = ['dashboard', 'helps', 'home', 'logs', 'reports', 'accounts', 'active_storage_attachments',
                       'active_storage_blobs', 'active_storage_variant_records', 'activities', 'ar_internal_metadata',
                       'attendances', 'cities', 'compaign_entries', 'compaigns', 'contacts', 'countries', 'crontests',
                       'daily_attendances', 'daily_books', 'daily_sales', 'db_backup_files', 'departments',
                       'expense_entries', 'expense_entry_vouchers', 'expense_types', 'expense_vouchers', 'expenses',
                       'follow_ups', 'gates', 'import_mappings', 'investments', 'item_types', 'items', 'ledger_books',
                       'links', 'loans', 'map_columns', 'materials', 'notes', 'order_items', 'orders', 'payments',
                       'pdf_template_elements', 'pdf_templates', 'pos_settings', 'product_categories',
                       'product_stock_exchanges', 'product_stocks', 'product_sub_categories', 'product_warranties',
                       'production_block_types', 'production_blocks', 'production_cycles', 'productions', 'daily_productions', 'products',
                       'profit_reports', 'property_installments', 'property_plans', 'purchase_sale_details',
                       'purchase_sale_items', 'raw_products', 'remarks', 'maintenances', 'salaries', 'salary_detail_product_quantities',
                       'salary_details', 'schema_migrations', 'sms_logs', 'staff_deals', 'staff_ledger_books',
                       'staff_raw_products', 'staffs', 'sticky_notes', 'sys_users', 'user_abilities', 'user_groups',
                       'user_permissions', 'user_types', 'users', 'versions', 'warranties', 'sms', 'sys_users/customer',
                       'sys_users/supplier', 'sys_users/own', 'crms', 'mobile_shop_product_purchases', 'deals', 'projects',
                       'project_expenses','project_investments', 'serial_numbers', 'sale_returns', 'dealers', 'chart_of_accounts',
                       'chart_of_account_links', 'sale_closes', 'purchase_returns', 'purchase_details', 'sale_returns' , 
                       'deal_types', 'lead_sources', 'lead_projects', 'lead_statuses', 'client_statuses', 'leads',
                       'sale_details','product_groups', 'analytics', 'reports', 'csv_templates', 'pdf_templates', 'records',
                      'account_types', 'team_members', 'task_types', 'contracts', 'contract_types',
                      'call_logs', 'pools', 'complaints',
                      'purchases', 'sales', 'purchase_items', 'sale_items', 'sales_invoices',
                      'sale_settlements', 'purchase_settlements', 'product_stock_logs', 'restaurant',
                      'branches', 'stock_transfers'].uniq.freeze

  # The modules this user has no permission row for: ones added to the list
  # after the user was created never got one (purchase_returns, the split
  # sales / purchases screens ...), and the page refuses a module with no row.
  def missing_permission_modules
    PERMISSION_MODULES - UserPermission.where(user_id: id).pluck(:module)
  end

  # A row for each module the user lacks, with the defaults of their highest
  # role. Run on create, and for every user by bin/rails user_permissions:fill;
  # rows the user already has are left as they are. A team member gets none;
  # a developer gets a super admin's (it used to get none, so a module added
  # later -- daily_productions ... -- was refused to developers, and tenants
  # run their top account as one). (It used to create a row per role held, and
  # a loop here added a purchase_returns row to user 139 for every user on
  # every new user.)
  def create_user_permission
    flags = default_permission_flags or return

    missing_permission_modules.each do |item|
      UserPermission.create(flags.merge(module: item, user_id: id, is_hidden: false))
    end
  end

  def default_permission_flags
    if developer? || super_admin?
      { can_create: true, can_read: true, can_update: true, can_delete: true }
    elsif admin?
      { can_create: true, can_read: true, can_update: true, can_delete: false }
    elsif staff? || salesman? || editor?
      { can_create: true, can_read: true, can_update: false, can_delete: false }
    elsif visitor?
      { can_create: false, can_read: true, can_update: false, can_delete: false }
    end
  end

  def allowed_valid_roles
    if super_admin?
      :admin
    elsif admin?
      :staff
    end
  end

  def allowed_to_view_roles_mask_for
    mask_for = []
    if super_admin?
      User.valid_roles[1..8].each do |msk|
        mask_for.push(User.mask_for msk)
      end
    elsif admin?
      User.valid_roles[1..8].each do |msk|
        mask_for.push(User.mask_for msk)
      end
    else
      User.valid_roles[1..8].each do |msk|
        mask_for.push(User.mask_for msk)
      end
    end
    mask_for
  end
  
  def dealer_allowed_to_view_roles_mask_for
    mask_for = []
    if super_admin?
      User.valid_roles[1..8].each do |msk|
        mask_for.push(User.mask_for msk)
      end
    elsif admin?
      User.valid_roles[2..8].each do |msk|
        mask_for.push(User.mask_for msk)
      end
    else staff?
      User.valid_roles[1..8].each do |msk|
        mask_for.push(User.mask_for msk)
      end
    end
    mask_for
  end

  def allowed_valid_roles_mask_for
    mask_for = []
    if super_admin?
      User.valid_roles[2..2].each do |msk|
        mask_for.push(User.mask_for msk)
      end
    elsif admin?
      User.valid_roles[0..1].each do |msk|
        mask_for.push(User.mask_for msk)
      end
    end
    mask_for
  end

  def created_by_ids_list_to_view
    ids_list = []
    if super_admin?
      ids_list.push(self.id)
    elsif admin?
      staff_list = User.where(created_by_id: self.id).uniq
      ids_list = staff_list.pluck(:id)
      ids_list.push(self.id)
    end
    ids_list
  end

  def crm_user_list
    ids_list = []
    staff_list = User.where(created_by_id: self.superAdmin).uniq
    ids_list = staff_list.pluck(:id) << self.superAdmin.id
    ids_list
  end


  def admin_staffs_ids
    ids_list = []
    if super_admin?
      ids_list.push(self.id)
    elsif admin?
      staff_list = User.where(created_by_id: self.id).uniq
      ids_list = staff_list.pluck(:id)
      ids_list.push(self.id)
    end
    ids_list
  end

  def superAdmin
    if super_admin?
      self
    elsif admin?
      User.find_by(id: created_by_id)
    elsif staff?
      # &. throughout: created_by_id is nil for every non-super-admin in some
      # tenants, so find_by returns nil and calling .super_admin? on it raised
      # NoMethodError -- which callers could not even guard with `&.` because
      # the error came from INSIDE this method. Returns nil instead, so
      # super_admin_company_name can fall back to the user's own company_type.
      admin_super = User.find_by(id: created_by_id)
      unless admin_super&.super_admin?
        admin_super = User.find_by(id: admin_super&.created_by_id)
      end
      admin_super
    elsif salesman? or visitor? or editor?
      admin_super = User.find_by(id: created_by_id)
      unless admin_super&.super_admin?
        admin_super = User.find_by(id: admin_super&.created_by_id)
      end
      admin_super
    else
      self
    end
  end

  def user_account
    self.accounts.last.id if self.accounts.present?
  end

  def team_member_ids
    team_members.pluck(:id)
  end

  def has_team_members?
    team_members.exists?
  end

  def can_view_team_data?
    has_team_members? || manager_id.present?
  end

  # `seen` guards against a manager_id loop in bad data: without it the walk
  # never ended and hung the request.
  def all_team_members
    all_members = []
    seen = Set[id]
    queue = team_members.to_a

    while queue.any?
      current_member = queue.shift
      next unless seen.add?(current_member.id)

      all_members << current_member
      queue.concat(current_member.team_members)
    end

    all_members
  end
  
  def all_team_member_ids
    all_team_members.pluck(:id)
  end

  # Recursive created_by chain (direct and indirect reports) for admin/super_admin hierarchy.
  # Walks one level per query and skips ids already seen. Without `seen`, a
  # user whose created_by_id is their own id (or any created_by loop) made this
  # loop forever: every dashboard load of that company pinned a worker at 100%
  # CPU, grew `ids` until the process ran out of memory, and flooded
  # production.log with cached "User Pluck" lines.
  #
  # skip_developers: leave developer accounts out and do not walk below them.
  # A developer is a platform account that provisions other companies' super
  # admins, so when one was itself created by a company's super admin the walk
  # ran through it into every company it provisioned. The visibility callers
  # pass true; the created_by loop check keeps the full walk.
  def self.descendant_ids_by_created_by(root_id, skip_developers: false)
    ids = []
    seen = Set[root_id]
    frontier = [root_id]
    developer_mask = mask_for(:developer)
    while frontier.any?
      rows = where(created_by_id: frontier)
      rows = rows.where('roles_mask IS NULL OR roles_mask & ? = 0', developer_mask) if skip_developers
      frontier = rows.pluck(:id).select { |cid| seen.add?(cid) }
      ids.concat(frontier)
    end
    ids
  end

  # V2 Team Members: who this user may view (performance / listing).
  # Super admin: self + created_by descendant tree.
  # Admin: same tree plus manager_id / team_members tree (legacy /team_members index parity).
  # Manager (has direct/indirect reports via manager_id): self + all_team_members.
  # Developer: everyone in the company they are currently switched into.
  # Staff / salesman / others: self only.
  def visible_team_member_ids
    if developer?
      company_member_ids
    elsif super_admin?
      ([id] + User.descendant_ids_by_created_by(id, skip_developers: true)).uniq
    elsif admin?
      ([id] + User.descendant_ids_by_created_by(id, skip_developers: true) + all_team_member_ids).uniq
    elsif has_team_members?
      ([id] + all_team_member_ids).uniq
    else
      [id]
    end
  end

  # Everyone in this user's current company: accounts filed under its
  # company_type, plus anyone its super admins created (directly or not).
  # users is shared by every company, so the team pages build on this rather
  # than User.all. Other developers are left out: their company_type follows
  # whichever company they last switched into.
  def company_member_ids
    company = superAdmin&.company_type.presence || company_type
    return [id] if company.blank?

    filed_ids = User.where(company_type: company).pluck(:id)
    admin_ids = User.where(id: filed_ids).select(&:super_admin?).map(&:id)
    created_ids = admin_ids.flat_map { |aid| User.descendant_ids_by_created_by(aid, skip_developers: true) }
    developer_mask = User.mask_for(:developer)

    ids = User.where(id: (filed_ids + created_ids).uniq)
              .where('roles_mask IS NULL OR roles_mask & ? = 0', developer_mask)
              .pluck(:id)
    ([id] + ids).uniq
  end

  # Would making `manager` this user's manager create a reporting loop?
  # all_team_members no longer hangs on one, but a loop still makes everyone
  # in it each other's report.
  def reporting_loop_with?(manager)
    manager.id == id || all_team_member_ids.include?(manager.id)
  end

  def self.ransackable_attributes(_auth_object = nil)
    %w[id name user_name manager_id email father_name created_at updated_at roles_mask]
  end

  def self.ransackable_associations(_auth_object = nil)
    %w[manager]
  end

  private

  # A user cannot be their own creator, or be created by someone they created:
  # either makes a created_by loop. The super admin's own Profile form posted
  # created_by_id = their own id (the only "Created by" choice it offered).
  def created_by_not_in_own_tree
    return if new_record? || created_by_id.blank?
    return unless created_by_id == id || User.descendant_ids_by_created_by(id).include?(created_by_id)

    errors.add(:created_by_id, "can't be this user or someone this user created")
  end
end
