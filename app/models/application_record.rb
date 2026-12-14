require 'English'
require 'fileutils'
require 'shellwords'

class ApplicationRecord < ActiveRecord::Base
  self.abstract_class = true
  include CsvMethods

  # Ransack 4 requires every searchable attribute and association to be
  # allowlisted per model; Ransack 2 (Rails 6.1) allowed everything by default.
  # These two methods restore that previous behaviour app-wide so the ~240
  # existing search forms keep working.
  #
  # This is the pre-upgrade security posture, not a weaker one - but it does
  # mean any column is reachable through `q[...]` params. Override in individual
  # models to narrow the surface where it matters.
  def self.ransackable_attributes(_auth_object = nil)
    column_names + _ransackers.keys
  end

  def self.ransackable_associations(_auth_object = nil)
    reflect_on_all_associations.map { |a| a.name.to_s }
  end

  def self.supports_balance_charts?
    true
  end

  # Capistrano's shared/ directory -- generated reports and database dumps go
  # here so they survive a redeploy, rather than into the release directory that
  # keep_releases rotates away.
  #
  # The previous expression was `File.join(Rails.root).split('/releases/')[0]`,
  # duplicated across five files. It only worked when Rails.root already
  # contained '/releases/', which is not the case when Passenger serves from the
  # `current` symlink -- there it silently produced <release>/shared instead.
  # Resolving the symlink first makes both layouts land in the same place, and
  # development (no releases/ at all) falls back to <app>/shared, which is
  # already in .gitignore.
  def self.deploy_shared_root
    real = File.realpath(Rails.root)
    root = real.include?('/releases/') ? real.split('/releases/').first : real
    Pathname.new(root).join('shared')
  end

  # Single source of truth for generated report paths -- writers and readers
  # duplicated this expression and must agree.
  #
  # kind: "reports" or "version_reports"
  def self.report_dir(kind, typeingly, date_for_folder, file_name)
    deploy_shared_root.join(kind.to_s, typeingly.to_s, date_for_folder.to_s, file_name.to_s)
  end

  # Where mysqldump output lands.
  def self.db_backup_root
    deploy_shared_root.join('db_backup')
  end

  def self.db_backup_dir_for(company_name, date = Date.today)
    db_backup_root.join(date.to_s.delete('-'), company_name.to_s).tap do |dir|
      FileUtils.mkdir_p(dir)
    end
  end

  # The database.yml entry the CURRENT request is actually connected to.
  #
  # Callers used to index database_configuration directly with
  # "#{Rails.env}_#{company_type}", which returns nil whenever the tenant has no
  # entry of its own -- and every use of the result then died on
  # "undefined method `[]' for nil". That is not an edge case: set_connection
  # below deliberately FALLS BACK to the plain Rails.env connection when a
  # tenant entry is missing (rescue AdapterNotSpecified), so a tenant can be
  # serving pages perfectly while its "#{env}_#{name}" key does not exist.
  #
  # Resolving through the same fallback keeps backup/restore pointed at the
  # database the request is really using, instead of guessing from the name.
  def self.request_database_config
    Rails.configuration.database_configuration[request_database_env] ||
      raise("No database.yml entry for #{request_database_env}")
  end

  # The NAME of that entry, for anything shelling out with RAILS_ENV= (the rake
  # tasks in BdBackupsController#import). Passing a name with no database.yml
  # entry aims db:drop / db:create / db:migrate at nothing at all.
  def self.request_database_env
    configs = Rails.configuration.database_configuration
    tenant  = RequestStore.store[:company_type]
    scoped  = "#{Rails.env}_#{tenant}"

    tenant.present? && configs.key?(scoped) ? scoped : Rails.env
  end

  # Dumps one tenant database and returns the gzipped path.
  #
  # There were three near-identical copies of this command (db.rake, dbd.rake,
  # BdBackupsController#export), all hardcoding `-h 127.0.0.1` and passing no
  # password -- which only worked while MySQL ran on the same box as the app.
  # Host, port, user and password now come from the database.yml entry, and the
  # password travels via MYSQL_PWD so it stays out of the process list.
  def self.dump_database!(company_name, db_config)
    datestamp   = Time.now.strftime('%Y%m%d_%H%M%S')
    backup_file = db_backup_dir_for(company_name).join("#{company_name}_#{datestamp}_dump.sql.gz")

    flags = [
      '--opt', '--skip-add-locks', '--single-transaction',
      "--host=#{db_config['host'] || '127.0.0.1'}",
      "--port=#{db_config['port'] || 3306}",
      "--user=#{db_config['username']}"
    ].shelljoin

    command = "mysqldump #{flags} #{Shellwords.escape(db_config['database'])} " \
              "| gzip > #{Shellwords.escape(backup_file.to_s)}"

    unless system({ 'MYSQL_PWD' => db_config['password'].to_s }, command)
      raise "mysqldump failed for #{db_config['database']} (exit #{$CHILD_STATUS&.exitstatus})"
    end

    backup_file
  end

  # WARNING: establish_connection rebinds the pool for ApplicationRecord and all
  # its subclasses PROCESS-WIDE, while the memo below is per-thread. Two threads
  # serving different tenants will therefore diverge: thread B's switch retargets
  # the pool thread A is still using, and thread A's memo stops it re-establishing.
  #
  # Run one thread per process until this moves to Rails 7.1's request-scoped
  # connects_to/connected_to. Passenger forks a process per request handler, so
  # the web side is safe; Sidekiq must stay at :concurrency: 1.
  #
  # The early return also asks the pool what it is bound to now
  # (pool_bound_to?), not just this thread's memo. Checking the memo alone made
  # the divergence above STICK: after another thread — or a job, or the
  # pos_settings tenant loop, which call establish_connection themselves —
  # moved the pool, this thread kept skipping the re-establish on every later
  # request and read the other company's tables until a restart (dev Puma runs
  # 5 threads; Salary debit's "Pay all" listed no staff while Credit wages, on
  # another thread, listed them). Now each request at least starts on its own
  # tenant; two tenants served at the same instant can still collide
  # mid-request.
  def self.set_connection
    want = connection_config_name_for_request

    # System Operator > Manage company edits database.yml in place (renamed
    # key, moved or repointed database). One stat per request; when the file
    # changed, every process reloads it and re-establishes even a pool already
    # bound to this tenant, which still points at the old database.
    reloaded = TenantRegistry.refresh!
    Thread.current[:ar_connection_key] = nil if reloaded

    return if Thread.current[:ar_connection_key] == want && pool_bound_to?(want)

    begin
      establish_connection(want)
    rescue ActiveRecord::AdapterNotSpecified
      # A company created from System Operator > New company after this
      # process booted: its database.yml entry exists but was never loaded.
      # Reload once and retry before treating the tenant as unconfigured.
      if TenantRegistry.refresh!
        begin
          establish_connection(want)
          Rails.cache.clear
          Thread.current[:ar_connection_key] = want
          return
        rescue ActiveRecord::AdapterNotSpecified
          nil
        end
      end

      want = Rails.env.to_sym
      return if Thread.current[:ar_connection_key] == want && pool_bound_to?(want)

      establish_connection(want)
    end

    # Cached values are keyed without a tenant, so anything cached under the
    # previous connection would leak across databases. Clear only on an actual
    # switch -- this used to run on every authenticated request.
    Rails.cache.clear

    Thread.current[:ar_connection_key] = want
  end

  def self.connection_config_name_for_request
    if RequestStore.store[:company_type].present?
      "#{Rails.env}_#{RequestStore.store[:company_type]}".to_sym
    else
      Rails.env.to_sym
    end
  end
  private_class_method :connection_config_name_for_request

  # The database.yml entry the process-wide pool currently serves, e.g.
  # "development_ews" (its env_name). False before any pool exists.
  def self.pool_bound_to?(key)
    connection_db_config.env_name == key.to_s
  rescue ActiveRecord::ConnectionNotEstablished
    false
  end
  private_class_method :pool_bound_to?

  def self.chart_of_account_pdf(file_name, file_type, typeingly, logs)
    if typeingly == 'daily'
      @search_of = 1.day.ago.all_day
    elsif typeingly == 'weekly'
      @search_of = 1.day.ago.all_week
    else
      @search_of = 1.day.ago.all_month
    end

    case file_type
    when 'chart-of-account'
      set_variables_chart_of_accounts
      @pdf_file_path = 'reports/chart_of_account_report.pdf.erb'
    when 'sysuser-ledger-book'
      set_variables_sys_user_ledger_book
      check_for_logs_or_reports(logs, 'ledgerbook', nil, 'ledger_books/sys_user_ledger_logs.pdf.erb',
                                'ledger_books/sys_user_ledger_report.pdf.erb')
    when 'staff-ledger-book'
      set_variables_staff_ledger_book
      check_for_logs_or_reports(logs, 'StaffLedgerBook', nil, 'staff_ledger_books/staff_ledger_book_logs.pdf.erb',
                                'staff_ledger_books/staff_ledger_book_report.pdf.erb')
    when 'sale'
      set_variables_sale('Sale')
      check_for_logs_or_reports(logs, 'PurchaseSaleDetail', 'Sale', 'purchase_sale_details/sale_details_logs.pdf.erb',
                                'purchase_sale_details/sale_details_report.pdf.erb')
    when 'purchase'
      set_variables_sale('Purchase')
      check_for_logs_or_reports(logs, 'PurchaseSaleDetail', 'Purchase', 'purchase_sale_details/sale_details_logs.pdf.erb',
                                'purchase_sale_details/sale_details_report.pdf.erb')
    when 'payment'
      set_variables_payment
      check_for_logs_or_reports(logs, 'Payment', nil, 'payments/payment_logs.pdf.erb',
                                'payments/payment_report.pdf.erb')
    when 'expense'
      set_variables_expense
      check_for_logs_or_reports(logs, 'ExpenseEntry', nil, 'expenses/expense_logs.pdf.erb',
                                'expenses/expense_report.pdf.erb')
    when 'investment'
      set_variables_investment
      check_for_logs_or_reports(logs, 'Investment', nil, 'investments/investment_logs.pdf.erb',
                                'investments/investment_report.pdf.erb')
    when 'payable'
      set_variables_payable_reciveable('payable')
      @pdf_file_path = 'sys_users/email_payable.pdf.erb'
    when 'recieveable'
      set_variables_payable_reciveable('recieveable')
      @pdf_file_path = 'sys_users/email_recieveable.pdf.erb'
    end
    pdf = WickedPdf.new.pdf_from_string(ApplicationController.new.render_to_string(
                                          template: @pdf_file_path,
                                          locals: @local_vars_hash,
                                          margin: {
                                            margin_top: @pos_setting&.pdf_margin_top.to_f,
                                            margin_right: @pos_setting&.pdf_margin_right.to_f,
                                            margin_bottom: @pos_setting&.pdf_margin_bottom.to_f,
                                            margin_left: @pos_setting&.pdf_margin_left.to_f
                                          },
                                          layout: 'task_reports_pdf.html',
                                          footer: {
                                            right: '[page] of [topage]'
                                          }))
    date_for_folder = Date.yesterday.to_s.gsub('-', '')

    # mkdir_p, not the previous non-recursive Dir.mkdir: the date and file_name
    # levels are both created here, and the old version raised Errno::ENOENT
    # whenever the parent did not already exist.
    report_root = logs.present? ? 'version_reports' : 'reports'
    pdf_name    = logs.present? ? "#{file_type}-logs.pdf" : "#{file_type}-report.pdf"
    pdf_dir     = report_dir(report_root, typeingly, date_for_folder, file_name)
    FileUtils.mkdir_p(pdf_dir)
    pdf_path = pdf_dir.join(pdf_name)

    File.open(pdf_path, 'wb') do |file|
      file.binmode
      file << pdf.force_encoding('UTF-8')
    end
    pdf_path
  end

  def self.check_for_logs_or_reports(logs, item_type, sale_purchase, logs_pdf_path, report_pdf_path)
    if logs.present?
      set_variables_of_logs(item_type, sale_purchase)
      @pdf_file_path = logs_pdf_path
    else
      @pdf_file_path = report_pdf_path
    end
  end

  def self.set_variables_chart_of_accounts
    @pos_setting = PosSetting.first
    @sys_user_payable = SysUser.where('balance > 0').order(:user_group)
    @sys_user_receiveable = SysUser.where('balance < 0').order(:user_group)
    @all_user = SysUser.all
    @user_types = UserType.all
    @staff_names = Staff.all
    @sys_user_payable_group = SysUser.where('balance > 0').group(:user_group).sum(:balance)
    @sys_user_receiveable_group = SysUser.where('balance < 0').group(:user_group).sum(:balance)
    @departments = Department.all
    @staff_reciveable = Staff.where('balance<0').where(deleted: false).sort_by{ |s| s.department_id.to_i }
    @staff_payable = Staff.where('balance>0').where(deleted: false).sort_by{ |s| s.department_id.to_i }
    @staff_payable_group = Staff.joins(:department).where('balance>0').where(deleted: false).group('departments.title').sum(:balance)
    @credit_salary_list = SalaryDetail.joins(:staff).where('amount>0').outside_vouchers.where(daily_book_id: nil).where.not(id: Payment.where(paymentable_type:"SalaryDetail").pluck(:paymentable_id)).group('staffs.name').sum(:amount)
    @credit_salary = SalaryDetail.joins(:staff).where('amount>0').outside_vouchers.where(daily_book_id: nil).where.not(id: Payment.where(paymentable_type:"SalaryDetail").pluck(:paymentable_id)).sum(:amount).to_f
    @sale_product_list = SaleItem.joins(:product).where(kind: 'Sale').group('products.title').having('sum(total_sale_price)>0').sum(:total_sale_price)
    @investments_debit = Investment.sum(:debit)
    @investments_credit = Investment.sum(:credit)
    @expense_total = ExpenseEntry.joins(:expense_type).sum(:amount)
    @expense_list = ExpenseEntry.joins(:expense_type).group('expense_types.title').having('sum(amount)>0').sum(:amount)

    if @pos_setting.present?
      if @pos_setting.sys_type == 'batha' or @pos_setting.sys_type == 'Factory'
        @pos_type_batha = true
      else
        @pos_type_batha = false
      end
    else
      @pos_type_batha = false
    end
    if @pos_type_batha.present?
      @salary_detail_list = SalaryDetail.joins(staff: :department).where(comment:["Payment Credit", nil]).where.not('departments.id>=4').group('departments.title').sum(:amount)
      @salary_detail_kharkar = SalaryDetail.joins(staff: :department).where(comment:["Payment Credit",nil]).where('khakar_credit>0').where.not('departments.id=4').sum(:khakar_credit)
      @salary_detail_total = SalaryDetail.joins(staff: :department).where(comment:["Payment Credit",nil]).where.not('departments.id>=4').sum(:amount)+SalaryDetail.joins(staff: :department).where(comment:["Payment Credit",nil]).where('khakar_credit>0').where.not('departments.id=4').sum(:khakar_credit)
      @khakar_salary_detail_list = SalaryDetail.joins(staff: :department).where(comment:["Payment Credit",nil]).where('khakar_credit>0').where.not('departments.id=4').group('departments.title').sum(:khakar_credit)
    else
      @salary_detail_list = SalaryDetail.joins(staff: :department).where(comment:["Payment Credit",nil]).where.not('departments.id=4').group('departments.title').sum(:amount)
      @salary_detail_kharkar = SalaryDetail.joins(staff: :department).where(comment:["Payment Credit",nil]).where('khakar_credit>0').where.not('departments.id=4').sum(:khakar_credit)
      @salary_detail_total = SalaryDetail.joins(staff: :department).where(comment:["Payment Credit",nil]).where.not('departments.id=4').sum(:amount)+SalaryDetail.joins(staff: :department).where(comment:["Payment Credit",nil]).where('khakar_credit>0').where.not('departments.id=4').sum(:khakar_credit)
      @khakar_salary_detail_list = SalaryDetail.joins(staff: :department).where(comment:["Payment Credit",nil]).where('khakar_credit>0').where.not('departments.id=4').group('departments.title').sum(:khakar_credit)
    end

    @purchase_sale_detail_discount_list = Sale.where(kind: 'Sale').where.not(discount_price:[nil,0])
    @purchase_item_list = PurchaseItem.joins(:item).where(kind: 'Purchase').group('items.title').having('sum(total_cost_price)>0').sum(:total_cost_price)
    @purchase_item_total = PurchaseItem.joins(:item).where(kind: 'Purchase').sum(:total_cost_price)
    @purchase_product_list = PurchaseItem.joins(:product).where(kind: 'Purchase').group('products.title').having('sum(total_cost_price)>0').sum(:total_cost_price)
    @purchase_product_total = PurchaseItem.joins(:product).where(kind: 'Purchase').sum(:total_cost_price)

    @sale_item_list = SaleItem.joins(:item).where(kind: 'Sale').group('items.title').having('sum(total_sale_price)>0').sum(:total_sale_price)
    @sale_item_total = SaleItem.joins(:item).where(kind: 'Sale').sum(:total_sale_price)
    @sale_product_total = SaleItem.joins(:product).where(kind: 'Sale').sum(:total_sale_price)
    @accounts = Account.all

    @local_vars_hash = {
      pos_setting: @pos_setting,
      sys_user_payable: @sys_user_payable,
      sys_user_receiveable: @sys_user_receiveable,
      all_user: @all_user,
      user_types: @user_types,
      staff_names: @staff_names,
      sys_user_payable_group: @sys_user_payable_group,
      sys_user_receiveable_group: @sys_user_receiveable_group,
      departments: @departments,
      staff_reciveable: @staff_reciveable,
      staff_payable: @staff_payable,
      staff_payable_group: @staff_payable_group,
      credit_salary_list: @credit_salary_list,
      credit_salary: @credit_salary,
      sale_product_list: @sale_product_list,
      investments_debit: @investments_debit,
      investments_credit: @investments_credit,
      expense_total: @expense_total,
      expense_list: @expense_list,
      purchase_sale_detail_discount_list: @purchase_sale_detail_discount_list,
      purchase_item_list: @purchase_item_list,
      purchase_item_total: @purchase_item_total,
      purchase_product_list: @purchase_product_list,
      purchase_product_total: @purchase_product_total,
      sale_item_list: @sale_item_list,
      sale_item_total: @sale_item_total,
      sale_product_total: @sale_product_total,
      accounts: @accounts,
      salary_detail_list: @salary_detail_list,
      salary_detail_kharkar: @salary_detail_kharkar,
      salary_detail_total: @salary_detail_total,
      khakar_salary_detail_list: @khakar_salary_detail_list
    }
  end

  def self.set_variables_of_logs(item_type, sale_purchase)
    if sale_purchase.present?
      vouchers = VoucherQuery.model_for(sale_purchase)
      @ledger_book_logs = PaperTrail::Version.where(item_id: vouchers.where(kind: sale_purchase), item_type: vouchers.name, created_at: @search_of).order('created_at desc')
    else
      @ledger_book_logs = PaperTrail::Version.where(item_type: item_type, created_at: @search_of).order('created_at desc')
    end
    @local_vars_hash = {
      logs_data: @ledger_book_logs,
      type: sale_purchase
    }
  end

  def self.set_variables_sys_user_ledger_book
    @ledger_books = LedgerBook.where(created_at: @search_of)
    @sys_user=SysUser.new(opening_balance: 0, created_at: DateTime.now)
    @ledger_books_pdf = LedgerBook.where(created_at: @search_of)
    @sys_users = SysUser.all
    @local_vars_hash = {
      ledger_books: @ledger_books,
      sys_user: @sys_user,
      ledger_books_pdf: @ledger_books_pdf,
      sys_users: @sys_users
    }
  end

  def self.set_variables_staff_ledger_book
    @staff_ledger_books_pdf = StaffLedgerBook.joins(:staff).where('credit>0 or debit>0 or credit<0 or debit<0')
                                             .where(created_at: @search_of).sort_by(&:created_at)
    @debit = @staff_ledger_books_pdf.pluck(:debit).compact.sum
    @credit = @staff_ledger_books_pdf.pluck(:credit).compact.sum
    @quantity = StaffLedgerBook.joins(:staff, :salary_detail)
                               .sum(:quantity) + StaffLedgerBook.joins(:staff, :salary_detail).sum(:khakar_remaning)
    @local_vars_hash = {
      staff_ledger_books_pdf: @staff_ledger_books_pdf,
      debit: @debit,
      credit: @credit,
      quantity: @quantity
    }
  end

  def self.set_variables_sale(type)
    @sys_users = SysUser.all
    @products = Product.all
    @staffs = Staff.all
    if type.eql? 'Sale'
      @products_sale_price = Sale.joins(sale_items: :product)
                                 .where(kind: type)
                                 .where('sale_items.product_id': @products)
                                 .where(sys_user_id: @sys_users,
                                        'sale_items.created_at': @search_of,
                                        kind: type)
                                 .group(:title).average('sale_items.sale_price')
      @products_sale = Sale.joins(sale_items: :product).where(kind: type)
                           .where('sale_items.product_id': @products)
                           .where(sys_user_id: @sys_users, 'sale_items.created_at': @search_of,kind: type)
                           .group(:title).sum(:total_sale_price)
      @products_count = Sale.joins(sale_items: :product).where(kind: type).where('sale_items.product_id': @products).where(sys_user_id: @sys_users, 'sale_items.created_at': @search_of,kind: type).group(:title).sum('sale_items.quantity')
      @products_sale_total = Sale.joins(sale_items: :product).where(kind: type).where('sale_items.product_id': @products).where(sys_user_id: @sys_users, 'sale_items.created_at': @search_of,kind: type).sum(:total_sale_price)
      @product_carriage = Sale.where(sys_user_id: @sys_users, created_at: @search_of, kind: type, staff_id: @staffs).sum(:carriage)
      @product_loading = Sale.where(sys_user_id: @sys_users, created_at: @search_of, kind: type, staff_id: @staffs).sum(:loading)
    else
      @products_sale_price = Purchase.joins(purchase_items: :product)
                                     .where(kind: type)
                                     .where('purchase_items.product_id': @products)
                                     .where(sys_user_id: @sys_users,
                                            'purchase_items.created_at': @search_of,
                                            kind: type)
                                     .group(:title).average(:cost_price)
      @products_sale = Purchase.joins(purchase_items: :product).where(kind: type)
                               .where('purchase_items.product_id': @products)
                               .where(sys_user_id: @sys_users, 'purchase_items.created_at': @search_of,kind: type)
                               .group(:title).sum(:total_cost_price)
      @products_count = Purchase.joins(purchase_items: :product).where(kind: type).where('purchase_items.product_id': @products).where(sys_user_id: @sys_users, 'purchase_items.created_at': @search_of,kind: type).group(:title).sum('purchase_items.quantity')
      @products_sale_total = Purchase.joins(purchase_items: :product).where(kind: type).where('purchase_items.product_id': @products).where(sys_user_id: @sys_users, 'purchase_items.created_at': @search_of,kind: type).sum(:total_cost_price)
      @product_carriage = Purchase.where(sys_user_id: @sys_users, created_at: @search_of, kind: type, staff_id: @staffs).sum(:carriage)
      @product_loading = Purchase.where(sys_user_id: @sys_users, created_at: @search_of, kind: type, staff_id: @staffs).sum(:loading)
    end
    @local_vars_hash = {
      products_sale_price: @products_sale_price,
      products_sale: @products_sale,
      products_count: @products_count,
      products_sale_total: @products_sale_total,
      product_carriage: @product_carriage,
      product_loading: @product_loading,
      type: type
    }
  end

  def self.set_variables_payment
    @payments = Payment.excluding_bill_accounts.where(created_at: @search_of)
    @local_vars_hash = {
      payments: @payments
    }
  end

  def self.set_variables_expense
    @expenses = Expense.order('id desc').where(created_at: @search_of)
    @expense_payment_total = Expense.joins(expense_entries: :payment).where('expenses.id': @expenses.pluck(:id), 'expenses.created_at': @search_of).sum(:debit)
    @local_vars_hash = {
      expenses: @expenses,
      expense_payment_total: @expense_payment_total
    }
  end

  def self.set_variables_investment
    @investments = Investment.where(created_at: @search_of)
    @local_vars_hash = {
      investments: @investments
    }
  end

  def self.set_variables_payable_reciveable(check)
    if check.eql? 'payable'
      @pr_data = SysUser.where('balance > 0 ')
    else
      @pr_data = SysUser.where('balance < 0 ')
    end
    @local_vars_hash = {
      pr_data: @pr_data
    }
  end
  # include PublicActivity::Model
  # tracked owner: Proc.new{ |controller, model| controller.current_user },
  #         parameters: :previous_changes
end
