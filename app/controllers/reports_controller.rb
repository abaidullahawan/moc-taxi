class ReportsController < ApplicationController
  # The figures are the user's branches' (BranchReadScope).
  reads_in_branches
  include CsvMethods
  def index
    @stf_active = activated_list("Staff").count
    @stf_terminated = terminated_list("Staff").count
    @stf_deleted = deleted_list("Staff").count
    @suppliers_active=SysUser.where(:user_group=>'Supplier',status: "Active").count
    @suppliers_terminated=SysUser.where(:user_group=>'Supplier',status: "Passive").count
    @suppliers_deleted=SysUser.where(:user_group=>'Supplier',status: "Deleted").count

    @customers_active=SysUser.where(:user_group=>'Customer',status: "Active").count
    @customers_terminated=SysUser.where(:user_group=>'Customer',status: "Passive").count
    @customers_deleted=SysUser.where(:user_group=>'Customer',status: "Deleted").count

    @Both_active=SysUser.where(:user_group=>'Both',status: "Active").count
    @Both_terminated=SysUser.where(:user_group=>'Both',status: "Passive").count
    @Both_deleted=SysUser.where(:user_group=>'Both',status: "Deleted").count
    if params[:q].present?
      @expense_type = params[:q][:expense_type_eq]
    end
  end


  def full_year_report
    current_year = Time.current.year
    @current_year = current_year
    years = []
    years << Expense.order(:created_at).first&.created_at&.year if Expense.exists?
    years.concat(VoucherQuery.headers.filter_map { |vouchers| vouchers.minimum(:created_at)&.year })
    years << Salary.order(:created_at).first&.created_at&.year if Salary.exists?
    oldest_year = years.min || current_year

    @full_year_expense_report = Hash.new
    @products_sale_quantity = Hash.new
    @products_sale = Hash.new
    @items_purchase_quantity = Hash.new
    @items_purchase = Hash.new
    @supplier_debit = Hash.new
    @customer_credit = Hash.new
    @production = Hash.new
    @staff_debit = Hash.new
    oldest_date = '01/01/'+oldest_year.to_s
    current_date =  '31/12/'+current_year.to_s
    @supplier = Purchase.where(kind: 'Purchase').pluck(:sys_user_id).uniq
    @customer = Sale.where(kind: 'Sale').pluck(:sys_user_id).uniq
    @full_year_expense_report_total = ExpenseEntry.where(created_at: (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day).sum(:amount)
    @products_sale_quantity_total = Sale.joins(sale_items: :product).where(kind: 'Sale').where('sale_items.created_at': (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day).sum('sale_items.quantity')
    @products_sale_total = Sale.joins(sale_items: :product).where(kind: 'Sale').where('sale_items.created_at': (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day).sum(:total_sale_price)
    @items_purchase_quantity_total = Purchase.joins(purchase_items: :item).where(kind: 'Purchase').where('purchase_items.created_at': (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day).sum('purchase_items.quantity')
    @items_purchase_total = Purchase.joins(purchase_items: :item).where(kind: 'Purchase').where('purchase_items.created_at': (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day).sum(:total_cost_price)
    @supplier_debit_total = LedgerBook.where(created_at: (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day, sys_user_id: @supplier).sum(:debit)
    @customer_credit_total = LedgerBook.where(created_at: (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day, sys_user_id: @customer).sum(:credit)
    @production_total = DailyBook.joins(:salary_details).where(created_at: (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day,department_id:3).sum('salary_details.quantity')
    @staff_debit_total = StaffLedgerBook.where(created_at: (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day).sum(:debit)

    (current_year).downto(oldest_year).each do |year|
      oldest_date = '01/01/'+year.to_s
      current_date = '31/12/'+year.to_s

      @full_year_expense_report[year] = ExpenseEntry.where(created_at: (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day).sum(:amount)
      @products_sale_quantity[year] = Sale.joins(sale_items: :product).where(kind: 'Sale').where('sale_items.created_at': (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day).sum('sale_items.quantity')
      @products_sale[year] = Sale.joins(sale_items: :product).where(kind: 'Sale').where('sale_items.created_at': (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day).sum(:total_sale_price)


      @items_purchase_quantity[year] = Purchase.joins(purchase_items: :item).where(kind: 'Purchase').where('purchase_items.created_at': (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day).sum('purchase_items.quantity')
      @items_purchase[year] = Purchase.joins(purchase_items: :item).where(kind: 'Purchase').where('purchase_items.created_at': (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day).sum(:total_cost_price)
      
      @supplier_debit[year] = LedgerBook.where(created_at: (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day, sys_user_id: @supplier).sum(:debit)

      @customer_credit[year] = LedgerBook.where(created_at: (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day, sys_user_id: @customer).sum(:credit)
      @production[year] = DailyBook.joins(:salary_details).where(created_at: (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day,department_id:3).sum('salary_details.quantity')

      @staff_debit[year] = StaffLedgerBook.where(created_at: (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day).sum(:debit)

    end
  end

  def full_month_report
    current_year = params[:year].present? ? params[:year] : Time.current.year
    @current_year = current_year
    current_month = params[:month].present? ? params[:month] : Time.current.month
    @current_month = current_month
    oldest_date = '01/01/'+current_year.to_s
    current_date = '31/12/'+current_year.to_s
    @full_year_expense_report = Hash.new
    @products_sale_quantity = Hash.new
    @products_sale = Hash.new
    @items_purchase_quantity = Hash.new
    @items_purchase = Hash.new
    @supplier_debit = Hash.new
    @customer_credit = Hash.new
    @production = Hash.new
    @staff_debit = Hash.new


    @supplier = Purchase.where(kind: 'Purchase').pluck(:sys_user_id).uniq
    @customer = Sale.where(kind: 'Sale').pluck(:sys_user_id).uniq
    @full_year_expense_report_total = ExpenseEntry.where(created_at: (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day).sum(:amount)
    @products_sale_quantity_total = Sale.joins(sale_items: :product).where(kind: 'Sale').where('sale_items.created_at': (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day).sum('sale_items.quantity')
    @products_sale_total = Sale.joins(sale_items: :product).where(kind: 'Sale').where('sale_items.created_at': (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day).sum(:total_sale_price)
    @items_purchase_quantity_total = Purchase.joins(purchase_items: :item).where(kind: 'Purchase').where('purchase_items.created_at': (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day).sum('purchase_items.quantity')
    @items_purchase_total = Purchase.joins(purchase_items: :item).where(kind: 'Purchase').where('purchase_items.created_at': (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day).sum(:total_cost_price)
    @supplier_debit_total = LedgerBook.where(created_at: (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day, sys_user_id: @supplier).sum(:debit)
    @customer_credit_total = LedgerBook.where(created_at: (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day, sys_user_id: @customer).sum(:credit)
    @production_total = DailyBook.joins(:salary_details).where(created_at: (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day,department_id:3).sum('salary_details.quantity')
    @staff_debit_total = StaffLedgerBook.where(created_at: (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day).sum(:debit)

    (1..12).each do |month|
      oldest_date = Date.new(current_year.to_i, month, 1)
      current_date = oldest_date.end_of_month

      @full_year_expense_report[month] = ExpenseEntry.where(created_at: (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day).sum(:amount)
      @products_sale_quantity[month] = Sale.joins(sale_items: :product).where(kind: 'Sale').where('sale_items.created_at': (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day).sum('sale_items.quantity')
      @products_sale[month] = Sale.joins(sale_items: :product).where(kind: 'Sale').where('sale_items.created_at': (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day).sum(:total_sale_price)


      @items_purchase_quantity[month] = Purchase.joins(purchase_items: :item).where(kind: 'Purchase').where('purchase_items.created_at': (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day).sum('purchase_items.quantity')
      @items_purchase[month] = Purchase.joins(purchase_items: :item).where(kind: 'Purchase').where('purchase_items.created_at': (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day).sum(:total_cost_price)
      
      @supplier_debit[month] = LedgerBook.where(created_at: (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day, sys_user_id: @supplier).sum(:debit)

      @customer_credit[month] = LedgerBook.where(created_at: (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day, sys_user_id: @customer).sum(:credit)
      @production[month] = DailyBook.joins(:salary_details).where(created_at: (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day,department_id:3).sum('salary_details.quantity')

      @staff_debit[month] = StaffLedgerBook.where(created_at: (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day).sum(:debit)

    end

  end

  def full_monthly_report

    current_year = params[:year].present? ? params[:year] : Time.current.year
    @current_year = current_year
    current_month = params[:month].present? ? params[:month] : Time.current.month
    @current_month = current_month
    current_day = params[:day].present? ? params[:day] : Time.current.day
    @current_day = current_day
    oldest_date = Date.new(current_year.to_i, current_month.to_i, 1)
    current_date = oldest_date.end_of_month
    @full_year_expense_report = Hash.new
    @products_sale_quantity = Hash.new
    @products_sale = Hash.new
    @items_purchase_quantity = Hash.new
    @items_purchase = Hash.new
    @supplier_debit = Hash.new
    @customer_credit = Hash.new
    @production = Hash.new
    @staff_debit = Hash.new


    @supplier = Purchase.where(kind: 'Purchase').pluck(:sys_user_id).uniq
    @customer = Sale.where(kind: 'Sale').pluck(:sys_user_id).uniq

    @full_year_expense_report_total = ExpenseEntry.where(created_at: (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day).sum(:amount)
    @products_sale_quantity_total = Sale.joins(sale_items: :product).where(kind: 'Sale').where('sale_items.created_at': (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day).sum('sale_items.quantity')
    @products_sale_total = Sale.joins(sale_items: :product).where(kind: 'Sale').where('sale_items.created_at': (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day).sum(:total_sale_price)
    @items_purchase_quantity_total = Purchase.joins(purchase_items: :item).where(kind: 'Purchase').where('purchase_items.created_at': (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day).sum('purchase_items.quantity')
    @items_purchase_total = Purchase.joins(purchase_items: :item).where(kind: 'Purchase').where('purchase_items.created_at': (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day).sum(:total_cost_price)
    @supplier_debit_total = LedgerBook.where(created_at: (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day, sys_user_id: @supplier).sum(:debit)
    @customer_credit_total = LedgerBook.where(created_at: (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day, sys_user_id: @customer).sum(:credit)
    @production_total = DailyBook.joins(:salary_details).where(created_at: (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day,department_id:3).sum('salary_details.quantity')
    @staff_debit_total = StaffLedgerBook.where(created_at: (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day).sum(:debit)

    (1..current_date.day).each do |day|
      oldest_date = Date.new(current_year.to_i, current_month.to_i, day)
      current_date = oldest_date

      @full_year_expense_report[day] = ExpenseEntry.where(created_at: (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day).sum(:amount)
      @products_sale_quantity[day] = Sale.joins(sale_items: :product).where(kind: 'Sale').where('sale_items.created_at': (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day).sum('sale_items.quantity')
      @products_sale[day] = Sale.joins(sale_items: :product).where(kind: 'Sale').where('sale_items.created_at': (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day).sum(:total_sale_price)


      @items_purchase_quantity[day] = Purchase.joins(purchase_items: :item).where(kind: 'Purchase').where('purchase_items.created_at': (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day).sum('purchase_items.quantity')
      @items_purchase[day] = Purchase.joins(purchase_items: :item).where(kind: 'Purchase').where('purchase_items.created_at': (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day).sum(:total_cost_price)
      
      @supplier_debit[day] = LedgerBook.where(created_at: (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day, sys_user_id: @supplier).sum(:debit)

      @customer_credit[day] = LedgerBook.where(created_at: (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day, sys_user_id: @customer).sum(:credit)
      @production[day] = DailyBook.joins(:salary_details).where(created_at: (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day,department_id:3).sum('salary_details.quantity')

      @staff_debit[day] = StaffLedgerBook.where(created_at: (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day).sum(:debit)

    end

  end
  
  def full_week_report
  end

  def full_day_report

    current_year = params[:year].present? ? params[:year] : Time.current.year
    @current_year = current_year
    current_month = params[:month].present? ? params[:month] : Time.current.month
    @current_month = current_month
    current_day = params[:day].present? ? params[:day] : Time.current.day
    @current_day = current_day
    
    oldest_date = Date.new(current_year.to_i, current_month.to_i, current_day.to_i)
    current_date = oldest_date
    @full_year_expense_report = Hash.new
    @products_sale_quantity = Hash.new
    @products_sale = Hash.new
    @items_purchase_quantity = Hash.new
    @items_purchase = Hash.new
    @supplier_debit = Hash.new
    @customer_credit = Hash.new
    @production = Hash.new
    @staff_debit = Hash.new
    
    @product = Product.all

    @supplier = Purchase.where(kind: 'Purchase').pluck(:sys_user_id).uniq
    @customer = Sale.where(kind: 'Sale').pluck(:sys_user_id).uniq

    @production = DailyBook.joins(salary_details: :salary_detail_product_quantities).where(created_at: (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day,department_id:3).group('salary_detail_product_quantities.product_id').having("SUM(salary_detail_product_quantities.quantity) > 0").sum('salary_detail_product_quantities.quantity')
    @production_total = DailyBook.joins(salary_details: :salary_detail_product_quantities).where(created_at: (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day,department_id:3).sum('salary_detail_product_quantities.quantity')
    
    @products_sale_quantity = Sale.joins([sale_items: :product], :sys_user, :staff).where(kind: 'Sale').where('sale_items.created_at': (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day).group('sys_users.name','staffs.name',:title).sum('sale_items.quantity')
    @products_sale_quantity_total = Sale.joins([sale_items: :product], :sys_user, :staff).where(kind: 'Sale').where('sale_items.created_at': (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day).sum('sale_items.quantity')
    @products_sale_price = Sale.joins([sale_items: :product], :sys_user, :staff).where(kind: 'Sale').where('sale_items.created_at': (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day).group('sys_users.name','staffs.name',:title).average('(sale_items.total_sale_price/sale_items.quantity)')
    @products_sale_total = Sale.joins([sale_items: :product], :sys_user, :staff).where(kind: 'Sale').where('sale_items.created_at': (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day).group('sys_users.name','staffs.name',:title).sum('sale_items.total_sale_price')
    @products_total = Sale.joins([sale_items: :product], :sys_user, :staff).where(kind: 'Sale').where('sale_items.created_at': (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day).sum('sale_items.total_sale_price')
    @products_sale = Sale.joins(sale_items: :product).where(kind: 'Sale').where('sale_items.created_at': (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day).sum(:total_sale_price)

    @items_purchase_quantity = Purchase.joins([purchase_items: :item], :sys_user).where(kind: 'Purchase').where('purchase_items.created_at': (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day).group('sys_users.name',:title).sum('purchase_items.quantity')
    @items_purchase_quantity_total = Purchase.joins([purchase_items: :item], :sys_user).where(kind: 'Purchase').where('purchase_items.created_at': (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day).sum('purchase_items.quantity')
    @items_purchase_price = Purchase.joins([purchase_items: :item], :sys_user).where(kind: 'Purchase').where('purchase_items.created_at': (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day).group('sys_users.name',:title).average('(purchase_items.total_cost_price/purchase_items.quantity)')
    @items_purchase_total = Purchase.joins([purchase_items: :item], :sys_user).where(kind: 'Purchase').where('purchase_items.created_at': (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day).group('sys_users.name',:title).sum('purchase_items.total_cost_price')
    @items_total = Purchase.joins([purchase_items: :item], :sys_user).where(kind: 'Purchase').where('purchase_items.created_at': (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day).sum('purchase_items.total_cost_price')
    @items_purcahse = Purchase.joins(purchase_items: :item).where(kind: 'Purchase').where('purchase_items.created_at': (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day).sum(:total_cost_price)

    @supplier_debit = LedgerBook.joins(:sys_user).where(created_at: (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day, sys_user_id: @supplier).group(:name).having('sum(debit)>0').sum(:debit)
    @customer_credit = LedgerBook.joins(:sys_user).where(created_at: (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day, sys_user_id: @customer).group(:name).having('sum(credit)>0').sum(:credit)
    @supplier_debit_total = LedgerBook.where(created_at: (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day, sys_user_id: @supplier).sum(:debit)
    @customer_credit_total = LedgerBook.where(created_at: (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day, sys_user_id: @customer).sum(:credit)

    @expense = ExpenseEntry.joins(:expense_type).where(created_at: (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day).group('expense_types.title').having('sum(amount)>0').sum(:amount)
    @expense_total = ExpenseEntry.where(created_at: (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day).sum(:amount)

    @staff_debit = StaffLedgerBook.joins(:staff).where(created_at: (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day).group(:name).having('sum(debit)>0').sum(:debit)
    @staff_debit_total = StaffLedgerBook.where(created_at: (oldest_date).to_date.beginning_of_day..(current_date).to_date.end_of_day).sum(:debit)


  end

  def chart_of_account

    @pos_setting = PosSetting.first
    @q = SysUser.where('balance > 0').order('user_group asc', 'name asc').ransack(params[:q])
    @sys_user_payable = @q.result

    @p = SysUser.where('balance < 0').order('user_group asc', 'name asc').ransack(params[:p])
    @sys_user_receiveable = @p.result

    @all_user = SysUser.all
    @user_types = UserType.all
    @staff_names = Staff.all
    @sys_user_payable_group = SysUser.where('balance > 0').group(:user_group).sum(:balance)
    @sys_user_receiveable_group = SysUser.where('balance < 0').group(:user_group).sum(:balance)
    @departments = Department.all
    @s = Staff.where('balance>0').where(deleted: false).order('department_id asc', 'name asc').ransack(params[:s])

    if params[:s].present?
      @name = params[:s][:id_eq]
      @department=params[:s][:department_id_eq]
    end

    @staff_payable = @s.result
    @staff_payable_group=Staff.joins(:department).where('balance>0').where(deleted: false).group('departments.title').sum(:balance)
    @credit_salary_list= SalaryDetail.joins(:staff).where('amount>0').outside_vouchers.where(daily_book_id: nil).where.not(id: Payment.where(paymentable_type:"SalaryDetail").pluck(:paymentable_id)).group('staffs.name').sum(:amount)
    @credit_salary =     SalaryDetail.joins(:staff).where('amount>0').outside_vouchers.where(daily_book_id: nil).where.not(id: Payment.where(paymentable_type:"SalaryDetail").pluck(:paymentable_id)).sum(:amount).to_f
    @k = Staff.where('balance<0').where(deleted: false).ransack(params[:k])
    if @k.result.count > 0
      @k.sorts = ['department_id asc','name asc'] if @k.sorts.empty?
    end
    if params[:k].present?
      @name = params[:k][:id_eq]
      @department=params[:k][:department_id_eq]
    end
    @staff_reciveable = @k.result
    @staff_reciveable_group=Staff.joins(:department).where('balance<0').where(deleted: false).group('departments.title').sum(:balance)

    @expense_total = ExpenseEntry.joins(:expense_type).sum(:amount)
    @expense_list = ExpenseEntry.joins(:expense_type).group('expense_types.title').having('sum(amount)>0').sum(:amount)

    @expense_total_credit = ExpenseEntry.joins(:expense_type).sum(:credit)
    @expense_list_credit = ExpenseEntry.joins(:expense_type).group('expense_types.title').having('sum(credit)>0').sum(:credit)

    @purchase_sale_detail_discount_list = Sale.where(kind: 'Sale').where.not(discount_price:[nil,0])
    @purchase_item_list = PurchaseItem.joins(:item).where(kind: 'Purchase').group('items.title').having('sum(total_cost_price)>0').sum(:total_cost_price)
    @purchase_item_total = PurchaseItem.joins(:item).where(kind: 'Purchase').sum(:total_cost_price)
    @purchase_product_list = PurchaseItem.joins(:product).where(kind: 'Purchase').group('products.title').having('sum(total_cost_price)>0').sum(:total_cost_price)
    @purchase_product_total = PurchaseItem.joins(:product).where(kind: 'Purchase').sum(:total_cost_price)

    @sale_item_list = SaleItem.joins(:item).where(kind: 'Sale').group('items.title').having('sum(total_sale_price)>0').sum(:total_sale_price)
    @sale_item_total = SaleItem.joins(:item).where(kind: 'Sale').sum(:total_sale_price)
    @sale_product_list = SaleItem.joins(:product).where(kind: 'Sale').group('products.title').having('sum(total_sale_price)>0').sum(:total_sale_price)
    @sale_product_total = SaleItem.joins(:product).where(kind: 'Sale').sum(:total_sale_price)
    @pos_type_batha=pos_type_batha
    if @pos_type_batha.present?
      @salary_detail_list = SalaryDetail.joins(staff: :department).where(comment:["Payment Credit",nil]).where.not('departments.id>=4').group('departments.title').sum(:amount)
      @salary_detail_kharkar    = SalaryDetail.joins(staff: :department).where(comment:["Payment Credit",nil]).where('khakar_credit>0').where.not('departments.id=4').sum(:khakar_credit)
      @salary_detail_total = SalaryDetail.joins(staff: :department).where(comment:["Payment Credit",nil]).where.not('departments.id>=4').sum(:amount)+SalaryDetail.joins(staff: :department).where(comment:["Payment Credit",nil]).where('khakar_credit>0').where.not('departments.id=4').sum(:khakar_credit)
      @khakar_salary_detail_list = SalaryDetail.joins(staff: :department).where(comment:["Payment Credit",nil]).where('khakar_credit>0').where.not('departments.id=4').group('departments.title').sum(:khakar_credit)
    else
      @salary_detail_list = SalaryDetail.joins(staff: :department).where(comment:["Payment Credit",nil]).where.not('departments.id=4').group('departments.title').sum(:amount)
      @salary_detail_kharkar    = SalaryDetail.joins(staff: :department).where(comment:["Payment Credit",nil]).where('khakar_credit>0').where.not('departments.id=4').sum(:khakar_credit)
      @salary_detail_total = SalaryDetail.joins(staff: :department).where(comment:["Payment Credit",nil]).where.not('departments.id=4').sum(:amount)+SalaryDetail.joins(staff: :department).where(comment:["Payment Credit",nil]).where('khakar_credit>0').where.not('departments.id=4').sum(:khakar_credit)
      @khakar_salary_detail_list = SalaryDetail.joins(staff: :department).where(comment:["Payment Credit",nil]).where('khakar_credit>0').where.not('departments.id=4').group('departments.title').sum(:khakar_credit)
    end
    @investments_debit = Investment.sum(:debit)
    @investments_credit = Investment.sum(:credit)
    @accounts = Account.all
    @root=root_url
    if params[:email].present?
      @pdf_index=render_to_string(:pdf => "chart of account",:template => 'reports/chart_of_account.pdf.erb',:filename => 'chart of account')
    end
    @loan_payable = Loan.sum(:credit)
    @loan_recievable = Loan.sum(:debit)
    if params[:submit_pdf_staff_with].present?
      request.format = 'pdf'
      @time = Time.zone.now
      time = @time.strftime("%d")+' '+@time.strftime("%b")+' '+@time.strftime("%y")+' '+@time.strftime("at %I:%M %p")
      name = 'Chart Of Account # '+time.to_s
      print_pdf(name,'pdf.html','A4')
    end
    if params[:email].present?
      @pos_setting=PosSetting.first
      subject = "#{@pos_setting.display_name} - chart of account"
      email = current_user.superAdmin.email_to.present? ? current_user.superAdmin.email_to : "info@munshionclick.com"
      pdf=[[@pdf_index,'chart_of_account']]
      ReportMailer.new_report_email(pdf,subject,email,"").deliver
      return redirect_to reports_chart_of_account_path
    end
    if params[:submit_csv].present?
      csv_data = chart_of_account_csv
      request.format = 'csv'
      respond_to do |format|
        format.html
        format.csv { send_data csv_data, filename: "Chart of Account - #{Date.today}.csv" }
      end
    end
    
    chart_of_account_analytics
    
  end

  def trial_balance

    @pos_setting=PosSetting.first
    @q = SysUser.where('balance > 0').ransack(params[:q])
    if @q.result.count > 0
      @q.sorts = ['user_group asc','name asc'] if @q.sorts.empty?
    end
    @sys_user_payable = @q.result
    @sys_user_payable_ledger_book_debit = LedgerBook.group('sys_user_id').sum(:debit)
    @sys_user_payable_ledger_book_credit = LedgerBook.group('sys_user_id').sum(:credit)
    @sys_user_payable_ledger_book_debit_total = LedgerBook.where('debit > 0').where(sys_user_id: @sys_user_payable.ids).sum(:debit)
    @sys_user_payable_ledger_book_credit_total = LedgerBook.where('credit > 0').where(sys_user_id: @sys_user_payable.ids).sum(:credit)

    @commissions_by_carriage = Sale.joins(:staff).where(kind: 'Sale').group('staffs.name').sum(:carriage)
    @commissions_group_carriage = SalaryDetail.joins(:staff).where(comment: 'Carriage').group('staffs.name').sum(:amount)
    @commissions_by_loading = Sale.joins(:staff).where(kind: 'Sale').group('staffs.name').sum(:Loading)
    @commissions_group_loading = SalaryDetail.joins(:staff).where(comment: 'Loading').group('staffs.name').sum(:amount)
    @cancelled_orders = OrderQuery.models.flat_map { |orders| orders.where(status: 'Cancel').to_a }

    @p =SysUser.where('balance < 0').ransack(params[:p])
    if @p.result.count > 0
      @p.sorts = ['user_group asc','name asc'] if @p.sorts.empty?
    end

    @sys_user_receiveable = @p.result
    @sys_user_receiveable_ledger_book_debit = LedgerBook.group('sys_user_id').sum(:debit)
    @sys_user_receiveable_ledger_book_credit = LedgerBook.group('sys_user_id').sum(:credit)
    @sys_user_receiveable_ledger_book_debit_total = LedgerBook.where('debit > 0').where(sys_user_id: @sys_user_receiveable.ids).sum(:debit)
    @sys_user_receiveable_ledger_book_credit_total = LedgerBook.where('credit > 0').where(sys_user_id: @sys_user_receiveable.ids).sum(:credit)


    @n = SysUser.where(balance: [0,nil]).ransack(params[:n])
    if @n.result.count > 0
      @n.sorts = ['user_group asc','name asc'] if @p.sorts.empty?
    end
    @sys_user_nill = @n.result
    @sys_user_nill_ledger_book_debit = LedgerBook.group('sys_user_id').sum(:debit)
    @sys_user_nill_ledger_book_credit = LedgerBook.group('sys_user_id').sum(:credit)
    @sys_user_nill_ledger_book_debit_total = LedgerBook.where('debit > 0').where(sys_user_id: @sys_user_nill.ids).sum(:debit)
    @sys_user_nill_ledger_book_credit_total = LedgerBook.where('credit > 0').where(sys_user_id: @sys_user_nill.ids).sum(:credit)


    @all_user =SysUser.all
    @user_types=UserType.all
    @staff_names=Staff.all
    @sys_user_payable_group=SysUser.where('balance > 0').group(:user_group).sum(:balance)
    @sys_user_receiveable_group=SysUser.where('balance < 0').group(:user_group).sum(:balance)
    @departments=Department.all
    @s = Staff.where('balance>0').where(deleted: false).ransack(params[:s])
    if @s.result.count > 0
      @s.sorts = ['department_id asc','name asc'] if @s.sorts.empty?
    end
    if params[:s].present?
      @name = params[:s][:id_eq]
      @department=params[:s][:department_id_eq]
    end

    @staff_payable = @s.result
    @staff_payable_group=Staff.joins(:department).where('balance>0').where(deleted: false).group('departments.title').sum(:balance)
    @credit_salary_list= SalaryDetail.joins(:staff).where('amount>0').outside_vouchers.where(daily_book_id: nil).where.not(id: Payment.where(paymentable_type:"SalaryDetail").pluck(:paymentable_id)).group('staffs.name').sum(:amount)
    @credit_salary =     SalaryDetail.joins(:staff).where('amount>0').outside_vouchers.where(daily_book_id: nil).where.not(id: Payment.where(paymentable_type:"SalaryDetail").pluck(:paymentable_id)).sum(:amount).to_f
    @staff_payable_ledger_book_debit = StaffLedgerBook.group('staff_id').sum(:debit)
    @staff_payable_ledger_book_credit = StaffLedgerBook.group('staff_id').sum(:credit)
    @staff_payable_ledger_book_debit_total = StaffLedgerBook.where('debit > 0').where(staff_id: @staff_payable.ids).sum(:debit)
    @staff_payable_ledger_book_credit_total = StaffLedgerBook.where('credit > 0').where(staff_id: @staff_payable.ids).sum(:credit)

    @k = Staff.where('balance<0').where(deleted: false).ransack(params[:k])
    if @k.result.count > 0
      @k.sorts = ['department_id asc','name asc'] if @k.sorts.empty?
    end
    if params[:k].present?
      @name = params[:k][:id_eq]
      @department=params[:k][:department_id_eq]
    end
    @staff_reciveable = @k.result
    @staff_reciveable_group=Staff.joins(:department).where('balance<0').where(deleted: false).group('departments.title').sum(:balance)
    @staff_reciveable_ledger_book_debit = StaffLedgerBook.group('staff_id').sum(:debit)
    @staff_reciveable_ledger_book_credit = StaffLedgerBook.group('staff_id').sum(:credit)
    @staff_reciveable_ledger_book_debit_total = StaffLedgerBook.where('debit > 0').where(staff_id: @staff_reciveable.ids).sum(:debit)
    @staff_reciveable_ledger_book_credit_total = StaffLedgerBook.where('credit > 0').where(staff_id: @staff_reciveable.ids).sum(:credit)


    @sn = Staff.where(balance: [0,nil]).where(deleted: false).ransack(params[:k])
    if @sn.result.count > 0
      @sn.sorts = ['department_id asc','name asc'] if @k.sorts.empty?
    end
    if params[:sn].present?
      @name = params[:sn][:id_eq]
      @department=params[:sn][:department_id_eq]
    end
    @staff_nill = @sn.result
    @staff_nill_group=Staff.joins(:department).where(balance: [0,nil]).where(deleted: false).group('departments.title').sum(:balance)
    @staff_nill_ledger_book_debit = StaffLedgerBook.group('staff_id').sum(:debit)
    @staff_nill_ledger_book_credit = StaffLedgerBook.group('staff_id').sum(:credit)
    @staff_nill_ledger_book_debit_total = StaffLedgerBook.where('debit > 0').where(staff_id: @staff_nill.ids).sum(:debit)
    @staff_nill_ledger_book_credit_total = StaffLedgerBook.where('credit > 0').where(staff_id: @staff_nill.ids).sum(:credit)


    @accounts = Account.all
    @account_debit = Payment.excluding_bill_accounts.joins(:account).group(:title).sum(:debit)
    @account_credit = Payment.excluding_bill_accounts.joins(:account).group(:title).sum(:credit)
    @account_debit_total = Payment.excluding_bill_accounts.joins(:account).sum(:debit)
    @account_credit_total = Payment.excluding_bill_accounts.joins(:account).sum(:credit)


    @expense_total = ExpenseEntry.joins(:expense_type).sum(:amount)
    @expense_list = ExpenseEntry.joins(:expense_type).group('expense_types.id','expense_types.title').sum(:amount)

    @credit_expense = ExpenseEntry.joins(:payment).joins(:expense_type).group('expense_types.title').sum(:debit)
    @total_credit_expense = ExpenseEntry.joins(:payment).sum(:debit)

    @purchase_sale_detail_discount_list = Sale.where(kind: 'Sale').where.not(discount_price:[nil,0])
    @purchase_item_list = PurchaseItem.joins(:item).where(kind: 'Purchase').group('items.title').having('sum(total_cost_price)>0').sum(:total_cost_price)
    @purchase_item_total = PurchaseItem.joins(:item).where(kind: 'Purchase').sum(:total_cost_price)
    @purchase_product_list = PurchaseItem.joins(:product).where(kind: 'Purchase').group('products.title').having('sum(total_cost_price)>0').sum(:total_cost_price)
    @purchase_product_total = PurchaseItem.joins(:product).where(kind: 'Purchase').sum(:total_cost_price)

    @sale_item_list = SaleItem.joins(:item).where(kind: 'Sale').group('items.title').having('sum(total_sale_price)>0').sum(:total_sale_price)
    @sale_item_total = SaleItem.joins(:item).where(kind: 'Sale').sum(:total_sale_price)
    @sale_product_list = SaleItem.joins(:product).where(kind: 'Sale').group('products.title').having('sum(total_sale_price)>0').sum(:total_sale_price)
    @sale_product_total = SaleItem.joins(:product).where(kind: 'Sale').sum(:total_sale_price)
    @pos_type_batha=pos_type_batha
    if @pos_type_batha.present?
      @salary_detail_list = SalaryDetail.joins(staff: :department).where(comment:["Payment Credit",nil]).where.not('departments.id>=4').group('departments.title').sum(:amount)
      @salary_detail_kharkar    = SalaryDetail.joins(staff: :department).where(comment:["Payment Credit",nil]).where('khakar_credit>0').where.not('departments.id=4').sum(:khakar_credit)
      @salary_detail_total = SalaryDetail.joins(staff: :department).where(comment:["Payment Credit",nil]).where.not('departments.id>=4').sum(:amount)+SalaryDetail.joins(staff: :department).where(comment:["Payment Credit",nil]).where('khakar_credit>0').where.not('departments.id=4').sum(:khakar_credit)
      @khakar_salary_detail_list = SalaryDetail.joins(staff: :department).where(comment:["Payment Credit",nil]).where('khakar_credit>0').where.not('departments.id=4').group('departments.title').sum(:khakar_credit)
    else
      @salary_detail_list = SalaryDetail.joins(staff: :department).where(comment:["Payment Credit",nil]).where.not('departments.id=4').group('departments.title').sum(:amount)
      @salary_detail_kharkar    = SalaryDetail.joins(staff: :department).where(comment:["Payment Credit",nil]).where('khakar_credit>0').where.not('departments.id=4').sum(:khakar_credit)
      @salary_detail_total = SalaryDetail.joins(staff: :department).where(comment:["Payment Credit",nil]).where.not('departments.id=4').sum(:amount)+SalaryDetail.joins(staff: :department).where(comment:["Payment Credit",nil]).where('khakar_credit>0').where.not('departments.id=4').sum(:khakar_credit)
      @khakar_salary_detail_list = SalaryDetail.joins(staff: :department).where(comment:["Payment Credit",nil]).where('khakar_credit>0').where.not('departments.id=4').group('departments.title').sum(:khakar_credit)
    end
    @investments_debit = Investment.sum(:debit)
    @investments_credit = Investment.sum(:credit)
    @accounts = Account.all
    @root=root_url

    return user_group_pdf if params[:user_group_pdf].present? || params[:without_zero_pdf].present?
    return user_group_all_pdf if params[:user_group_all_pdf].present?

    if params[:email].present?
      @pdf_index=render_to_string(:pdf => "trial balance",:template => 'reports/trial_balance.pdf.erb',:filename => 'trail balance')
    end
    if params[:submit_pdf_staff_with].present?
      request.format = 'pdf'
      @time = Time.zone.now
      time = @time.strftime("%d")+' '+@time.strftime("%b")+' '+@time.strftime("%y")+' '+@time.strftime("at %I:%M %p")
      name = 'Trail Balance # '+time.to_s
      print_pdf(name,'pdf.html','A4')
    end
    if params[:email].present?
      @pos_setting=PosSetting.first
      subject = "#{@pos_setting.display_name} - trail balance"
      email = current_user.superAdmin.email_to.present? ? current_user.superAdmin.email_to : "info@munshionclick.com"
      pdf=[[@pdf_index,'trail_balance']]
      ReportMailer.new_report_email(pdf,subject,email,"").deliver
      return redirect_to reports_chart_of_account_path
    end
    if params[:submit_csv].present?
      csv_data = trail_balance_csv
      request.format = 'csv'
      respond_to do |format|
        format.html
        format.csv { send_data csv_data, filename: "Trail Balance - #{Date.today}.csv" }
      end
    end
  end
  
  def total_expense
    @start_date = Date.today.beginning_of_month
    @end_date = Date.today.end_of_day
    if params.dig(:q, :created_at_gteq).present? || params.dig(:q, :created_at_lteq).present?
      @start_date = params[:q][:created_at_gteq]
      @end_date = params[:q][:created_at_lteq].to_date.end_of_day
      @q = Expense.includes(:expense_type, :expense_entries, :account).ransack(params[:q])
      @p = Salary.joins(staff: :department).includes(staff: :department).order('salaries.created_at DESC').ransack(params[:q])
      @n = LedgerBook.outside_vouchers_and_orders.where.not(debit: [0, nil])
                     .order('created_at DESC').ransack(params[:q])
    else
      @q = Expense.includes(:expense_type, :expense_entries, :account).where(created_at: @start_date..@end_date).ransack(params[:q])
      @p = Salary.joins(staff: :department).includes(staff: :department).where(created_at: @start_date..@end_date).order('salaries.created_at DESC').ransack(params[:q])
      @n = LedgerBook.outside_vouchers_and_orders.where.not(debit: [0, nil])
                     .where(created_at: @start_date..@end_date)
                     .order('created_at DESC').ransack(params[:q])
    end
    @departments = Department.all
    # @salaries = @p.result.page(params[:salary_page]).per(50)
    @salaries_by_department = @p.result.group_by { |salary| salary.staff&.department }
    @ledger_books = @n.result.page(params[:ledger_book_page]).per(50)
    @expenses = @q.result.page(params[:expense_page]).per(50)
    @expense_total = Expense.where(id: @q.result&.pluck(:id)&.uniq)&.sum(:expense)
    # @paid_total = @salaries.sum(:paid_salary)
    # @advance_total = @salaries.sum(:advance)
    @debit_total = @ledger_books.sum(:debit)
    return unless params[:submit_pdf].present?

    @expenses = @q.result
    @salaries = @p.result
    @ledger_books = @n.result
    print_pdf('total_expense', 'pdf.html', 'A4')
  end

  def project_expense
    @start_date = Date.today.beginning_of_month
    @end_date = Date.today.end_of_day
    if params.dig(:q, :created_at_gteq).present? || params.dig(:q, :created_at_lteq).present?
      @start_date = params[:q][:created_at_gteq].to_date.beginning_of_day
      @end_date = params[:q][:created_at_lteq].to_date.end_of_day
      @q = Expense.includes(:expense_type, :expense_entries, :account).order('created_at DESC').ransack(params[:q])
      @p = Salary.order('created_at DESC').ransack(params[:q])
      @n = LedgerBook.outside_vouchers_and_orders.where.not(debit: [0, nil]).order('created_at DESC').ransack(params[:q])
    else
      @q = Expense.includes(:expense_type, :expense_entries, :account).where(created_at: @start_date..@end_date).order('created_at DESC').ransack(params[:q])
      @p = Salary.where(created_at: @start_date..@end_date).order('created_at DESC').ransack(params[:q])
      @n = LedgerBook.outside_vouchers_and_orders.where.not(debit: [0, nil]).where(created_at: @start_date..@end_date).order('created_at DESC').ransack(params[:q])
    end
    @investors = SysUser.includes(:ledger_books).where(user_group: 5)
    @investments_sum = @investors.where('ledger_books.created_at': @start_date..@end_date).group(:id).sum(:credit)
    @departments = Department.all
    @salaries = @p.result.page(params[:salary_page]).per(50)
    @ledger_books = @n.result.page(params[:ledger_book_page]).per(50)
    @expenses = @q.result.page(params[:expense_page]).per(50)
    @expense_total = @q.result.sum(:expense)
    @paid_total = @salaries.sum(:paid_salary)
    @advance_total = @salaries.sum(Salary.advance_paid_sql)
    @debit_total = @ledger_books.sum(:debit)
    @total_investment_credit = @investors.sum(:balance)
    @sum_of_all = (@expense_total.to_f.round(2) + @paid_total.to_f.round(2) + @advance_total.to_f.round(2) + @debit_total.to_f.round(2)).round(2)
    if params[:submit_pdf].present?
      @expenses = @q.result
      @salaries = @p.result
      @ledger_books = @n.result
      request.format = 'pdf'
      respond_to do |format|
        format.html
        format.pdf do
          render pdf: 'index_staff_wise',
          layout: 'pdf.html',
          page_size: 'A4',
          margin_top: '0',
          margin_right: '0',
          margin_bottom: '0',
          margin_left: '0',
          footer:  {             # optional, use 'pdf_plain' for a pdf_plain.html.pdf.erb file, defaults to main layout
            right: '[page] of [topage]'},
          encoding: "UTF-8",
          show_as_html: (params[:debug].present? || false)
        end
      end
    end
  end

  def six_trial_balance

    from_date = params[:q][:created_at_lteq].to_date.beginning_of_day
    to_date = params[:q][:created_at_gteq].to_date.end_of_day

    #sys_users_data
    @sys_users = SysUser.all.order(['user_group asc', 'name asc'])

    sys_user_ids = @sys_users.ids

    @ledger_books_current = LedgerBook.where(sys_user_id: sys_user_ids)
                                      .where('created_at BETWEEN ? AND ?', from_date, to_date)

    @ledger_books_opening = LedgerBook.where(sys_user_id: sys_user_ids)
                                      .where('created_at < ?', from_date)

    @ledger_books_closing = LedgerBook.where(sys_user_id: sys_user_ids)
                                      .where('created_at > ?', to_date)

    @sys_user_ledger_book_debit_current = @ledger_books_current.group('sys_user_id').sum(:debit)
    @sys_user_ledger_book_credit_current = @ledger_books_current.group('sys_user_id').sum(:credit)
    @sys_user_ledger_book_debit_current_total = @ledger_books_current.sum(:debit)
    @sys_user_ledger_book_credit_current_total = @ledger_books_current.sum(:credit)

    @sys_user_ledger_book_debit_opening = @ledger_books_opening.group('sys_user_id').sum(:debit)
    @sys_user_ledger_book_credit_opening = @ledger_books_opening.group('sys_user_id').sum(:credit)
    @sys_user_ledger_book_debit_opening_total = @ledger_books_opening.sum(:debit)
    @sys_user_ledger_book_credit_opening_total = @ledger_books_opening.sum(:credit)

    @sys_user_ledger_book_debit_closing = @ledger_books_closing.group('sys_user_id').sum(:debit)
    @sys_user_ledger_book_credit_closing = @ledger_books_closing.group('sys_user_id').sum(:credit)
    @sys_user_ledger_book_debit_closing_total = @ledger_books_closing.sum(:debit)
    @sys_user_ledger_book_credit_closing_total = @ledger_books_closing.sum(:credit)

    # staffs_data
    @staffs = Staff.all.order(['department_id asc', 'name asc'])
    staff_ids = @staffs.ids

    @ledger_books_current = StaffLedgerBook.where(staff_id: staff_ids)
                                           .where('created_at BETWEEN ? AND ?', from_date, to_date)

    @ledger_books_opening = StaffLedgerBook.where(staff_id: staff_ids)
                                           .where('created_at < ?', from_date)

    @ledger_books_closing = StaffLedgerBook.where(staff_id: staff_ids)
                                           .where('created_at > ?', to_date)

    @staff_ledger_book_debit_current = @ledger_books_current.group('staff_id').sum(:debit)
    @staff_ledger_book_credit_current = @ledger_books_current.group('staff_id').sum(:credit)
    @staff_ledger_book_debit_current_total = @ledger_books_current.sum(:debit)
    @staff_ledger_book_credit_current_total = @ledger_books_current.sum(:credit)

    @staff_ledger_book_debit_opening = @ledger_books_opening.group('staff_id').sum(:debit)
    @staff_ledger_book_credit_opening = @ledger_books_opening.group('staff_id').sum(:credit)
    @staff_ledger_book_debit_opening_total = @ledger_books_opening.sum(:debit)
    @staff_ledger_book_credit_opening_total = @ledger_books_opening.sum(:credit)

    @staff_ledger_book_debit_closing = @ledger_books_closing.group('staff_id').sum(:debit)
    @staff_ledger_book_credit_closing = @ledger_books_closing.group('staff_id').sum(:credit)
    @staff_ledger_book_debit_closing_total = @ledger_books_closing.sum(:debit)
    @staff_ledger_book_credit_closing_total = @ledger_books_closing.sum(:credit)

    #accounts_data

    @accounts = Account.all
    account_ids = @accounts.ids

    @account_current = Payment.where(account_id: account_ids)
                              .where('created_at BETWEEN ? AND ?', from_date, to_date)

    @account_opening = Payment.where(account_id: account_ids)
                              .where('created_at < ?', from_date)

    @account_closing = Payment.where(account_id: account_ids)
                              .where('created_at > ?', to_date)

    @account_debit_current = @account_current.group('account_id').sum(:debit)
    @account_credit_current = @account_current.group('account_id').sum(:credit)
    @account_debit_current_total = @account_current.sum(:debit)
    @account_credit_current_total = @account_current.sum(:credit)

    @account_debit_opening = @account_opening.group('account_id').sum(:debit)
    @account_credit_opening = @account_opening.group('account_id').sum(:credit)
    @account_debit_opening_total = @account_opening.sum(:debit)
    @account_credit_opening_total = @account_opening.sum(:credit)

    @account_debit_closing = @account_closing.group('account_id').sum(:debit)
    @account_credit_closing = @account_closing.group('account_id').sum(:credit)
    @account_debit_closing_total = @account_closing.sum(:debit)
    @account_credit_closing_total = @account_closing.sum(:credit)

    request.format = 'pdf'
    @time = Time.zone.now
    time = @time.strftime("%d")+' '+@time.strftime("%b")+' '+@time.strftime("%y")+' '+@time.strftime("at %I:%M %p")
    name = '6 Trail Balance # '+time.to_s
    print_pdf(name,'pdf.html','A4')
  end

  def user_group_pdf
    @sys_user_payable_customer, @sys_user_payable_customer_ledger_book_debit, @sys_user_payable_customer_ledger_book_credit, @sys_user_payable_customer_ledger_book_debit_total, @sys_user_payable_customer_ledger_book_credit_total = get_payable_data(0)
    @sys_user_payable_own, @sys_user_payable_own_ledger_book_debit, @sys_user_payable_own_ledger_book_credit, @sys_user_payable_own_ledger_book_debit_total, @sys_user_payable_own_ledger_book_credit_total = get_payable_data(4)
    @sys_user_payable_supplier, @sys_user_payable_supplier_ledger_book_debit, @sys_user_payable_supplier_ledger_book_credit, @sys_user_payable_supplier_ledger_book_debit_total, @sys_user_payable_supplier_ledger_book_credit_total = get_payable_data(1)
    @sys_user_payable_salesman, @sys_user_payable_salesman_ledger_book_debit, @sys_user_payable_salesman_ledger_book_credit, @sys_user_payable_salesman_ledger_book_debit_total, @sys_user_payable_salesman_ledger_book_credit_total = get_payable_data(3)
    @sys_user_payable_both, @sys_user_payable_both_ledger_book_debit, @sys_user_payable_both_ledger_book_credit, @sys_user_payable_both_ledger_book_debit_total, @sys_user_payable_both_ledger_book_credit_total = get_payable_data(2)
    @sys_user_payable_investor, @sys_user_payable_investor_ledger_book_debit, @sys_user_payable_investor_ledger_book_credit, @sys_user_payable_investor_ledger_book_debit_total, @sys_user_payable_investor_ledger_book_credit_total = get_payable_data(5)
    @sys_user_payable_investment, @sys_user_payable_investment_ledger_book_debit, @sys_user_payable_investment_ledger_book_credit, @sys_user_payable_investment_ledger_book_debit_total, @sys_user_payable_investment_ledger_book_credit_total = get_payable_data(6)
    @sys_user_payable_worker, @sys_user_payable_worker_ledger_book_debit, @sys_user_payable_worker_ledger_book_credit, @sys_user_payable_worker_ledger_book_debit_total, @sys_user_payable_worker_ledger_book_credit_total = get_payable_data(7)
    @sys_user_payable_other, @sys_user_payable_other_ledger_book_debit, @sys_user_payable_other_ledger_book_credit, @sys_user_payable_other_ledger_book_debit_total, @sys_user_payable_other_ledger_book_credit_total = get_payable_data(8)
    @sys_user_payable_landlord, @sys_user_payable_landlord_ledger_book_debit, @sys_user_payable_landlord_ledger_book_credit, @sys_user_payable_landlord_ledger_book_debit_total, @sys_user_payable_landlord_ledger_book_credit_total = get_payable_data(9)
    @sys_user_payable_md_investment, @sys_user_payable_md_investment_ledger_book_debit, @sys_user_payable_md_investment_ledger_book_credit, @sys_user_payable_md_investment_ledger_book_debit_total, @sys_user_payable_md_investment_ledger_book_credit_total = get_payable_data(10)

    @sys_user_recievable_customer, @sys_user_recievable_customer_ledger_book_debit, @sys_user_recievable_customer_ledger_book_credit, @sys_user_recievable_customer_ledger_book_debit_total, @sys_user_recievable_customer_ledger_book_credit_total = get_recievable_data(0)
    @sys_user_recievable_own, @sys_user_recievable_own_ledger_book_debit, @sys_user_recievable_own_ledger_book_credit, @sys_user_recievable_own_ledger_book_debit_total, @sys_user_recievable_own_ledger_book_credit_total = get_recievable_data(4)
    @sys_user_recievable_supplier, @sys_user_recievable_supplier_ledger_book_debit, @sys_user_recievable_supplier_ledger_book_credit, @sys_user_recievable_supplier_ledger_book_debit_total, @sys_user_recievable_supplier_ledger_book_credit_total = get_recievable_data(1)
    @sys_user_recievable_salesman, @sys_user_recievable_salesman_ledger_book_debit, @sys_user_recievable_salesman_ledger_book_credit, @sys_user_recievable_salesman_ledger_book_debit_total, @sys_user_recievable_salesman_ledger_book_credit_total = get_recievable_data(3)
    @sys_user_recievable_both, @sys_user_recievable_both_ledger_book_debit, @sys_user_recievable_both_ledger_book_credit, @sys_user_recievable_both_ledger_book_debit_total, @sys_user_recievable_both_ledger_book_credit_total = get_recievable_data(2)
    @sys_user_recievable_investor, @sys_user_recievable_investor_ledger_book_debit, @sys_user_recievable_investor_ledger_book_credit, @sys_user_recievable_investor_ledger_book_debit_total, @sys_user_recievable_investor_ledger_book_credit_total = get_recievable_data(5)
    @sys_user_recievable_investment, @sys_user_recievable_investment_ledger_book_debit, @sys_user_recievable_investment_ledger_book_credit, @sys_user_recievable_investment_ledger_book_debit_total, @sys_user_recievable_investment_ledger_book_credit_total = get_recievable_data(6)
    @sys_user_recievable_worker, @sys_user_recievable_worker_ledger_book_debit, @sys_user_recievable_worker_ledger_book_credit, @sys_user_recievable_worker_ledger_book_debit_total, @sys_user_recievable_worker_ledger_book_credit_total = get_recievable_data(7)
    @sys_user_recievable_other, @sys_user_recievable_other_ledger_book_debit, @sys_user_recievable_other_ledger_book_credit, @sys_user_recievable_other_ledger_book_debit_total, @sys_user_recievable_other_ledger_book_credit_total = get_recievable_data(8)
    @sys_user_recievable_landlord, @sys_user_recievable_landlord_ledger_book_debit, @sys_user_recievable_landlord_ledger_book_credit, @sys_user_recievable_landlord_ledger_book_debit_total, @sys_user_recievable_landlord_ledger_book_credit_total = get_recievable_data(9)
    @sys_user_recievable_md_investment, @sys_user_recievable_md_investment_ledger_book_debit, @sys_user_recievable_md_investment_ledger_book_credit, @sys_user_recievable_md_investment_ledger_book_debit_total, @sys_user_recievable_md_investment_ledger_book_credit_total = get_recievable_data(10)

    @sys_user_nil_customer, @sys_user_nil_customer_ledger_book_debit, @sys_user_nil_customer_ledger_book_credit, @sys_user_nil_customer_ledger_book_debit_total, @sys_user_nil_customer_ledger_book_credit_total = get_nil_data(0)
    @sys_user_nil_own, @sys_user_nil_own_ledger_book_debit, @sys_user_nil_own_ledger_book_credit, @sys_user_nil_own_ledger_book_debit_total, @sys_user_nil_own_ledger_book_credit_total = get_nil_data(4)
    @sys_user_nil_supplier, @sys_user_nil_supplier_ledger_book_debit, @sys_user_nil_supplier_ledger_book_credit, @sys_user_nil_supplier_ledger_book_debit_total, @sys_user_nil_supplier_ledger_book_credit_total = get_nil_data(1)
    @sys_user_nil_salesman, @sys_user_nil_salesman_ledger_book_debit, @sys_user_nil_salesman_ledger_book_credit, @sys_user_nil_salesman_ledger_book_debit_total, @sys_user_nil_salesman_ledger_book_credit_total = get_nil_data(3)
    @sys_user_nil_both, @sys_user_nil_both_ledger_book_debit, @sys_user_nil_both_ledger_book_credit, @sys_user_nil_both_ledger_book_debit_total, @sys_user_nil_both_ledger_book_credit_total = get_nil_data(2)
    @sys_user_nil_investor, @sys_user_nil_investor_ledger_book_debit, @sys_user_nil_investor_ledger_book_credit, @sys_user_nil_investor_ledger_book_debit_total, @sys_user_nil_investor_ledger_book_credit_total = get_nil_data(5)
    @sys_user_nil_investment, @sys_user_nil_investment_ledger_book_debit, @sys_user_nil_investment_ledger_book_credit, @sys_user_nil_investment_ledger_book_debit_total, @sys_user_nil_investment_ledger_book_credit_total = get_nil_data(6)
    @sys_user_nil_worker, @sys_user_nil_worker_ledger_book_debit, @sys_user_nil_worker_ledger_book_credit, @sys_user_nil_worker_ledger_book_debit_total, @sys_user_nil_worker_ledger_book_credit_total = get_nil_data(7)
    @sys_user_nil_other, @sys_user_nil_other_ledger_book_debit, @sys_user_nil_other_ledger_book_credit, @sys_user_nil_other_ledger_book_debit_total, @sys_user_nil_other_ledger_book_credit_total = get_nil_data(8)
    @sys_user_nil_landlord, @sys_user_nil_landlord_ledger_book_debit, @sys_user_nil_landlord_ledger_book_credit, @sys_user_nil_landlord_ledger_book_debit_total, @sys_user_nil_landlord_ledger_book_credit_total = get_nil_data(9)
    @sys_user_nil_md_investment, @sys_user_nil_md_investment_ledger_book_debit, @sys_user_nil_md_investment_ledger_book_credit, @sys_user_nil_md_investment_ledger_book_debit_total, @sys_user_nil_md_investment_ledger_book_credit_total = get_nil_data(10)

    @departments_for_staffs = Department.joins(staffs: :staff_ledger_books).includes(staffs: :staff_ledger_books)

    request.format = 'pdf'
    @time = Time.zone.now
    time = @time.strftime("%d")+' '+@time.strftime("%b")+' '+@time.strftime("%y")+' '+@time.strftime("at %I:%M %p")
    name = 'Trail Balance # '+time.to_s
    print_pdf(name,'pdf.html','A4')
  end

  def user_group_all_pdf
    @sys_user_customer, @sys_user_customer_ledger_book_debit, @sys_user_customer_ledger_book_credit, @sys_user_customer_ledger_book_debit_total, @sys_user_customer_ledger_book_credit_total = get_all_data(0)
    @sys_user_own, @sys_user_own_ledger_book_debit, @sys_user_own_ledger_book_credit, @sys_user_own_ledger_book_debit_total, @sys_user_own_ledger_book_credit_total = get_all_data(4)
    @sys_user_supplier, @sys_user_supplier_ledger_book_debit, @sys_user_supplier_ledger_book_credit, @sys_user_supplier_ledger_book_debit_total, @sys_user_supplier_ledger_book_credit_total = get_all_data(1)
    @sys_user_salesman, @sys_user_salesman_ledger_book_debit, @sys_user_salesman_ledger_book_credit, @sys_user_salesman_ledger_book_debit_total, @sys_user_salesman_ledger_book_credit_total = get_all_data(3)
    @sys_user_both, @sys_user_both_ledger_book_debit, @sys_user_both_ledger_book_credit, @sys_user_both_ledger_book_debit_total, @sys_user_both_ledger_book_credit_total = get_all_data(2)
    @sys_user_investor, @sys_user_investor_ledger_book_debit, @sys_user_investor_ledger_book_credit, @sys_user_investor_ledger_book_debit_total, @sys_user_investor_ledger_book_credit_total = get_all_data(5)
    @sys_user_investment, @sys_user_investment_ledger_book_debit, @sys_user_investment_ledger_book_credit, @sys_user_investment_ledger_book_debit_total, @sys_user_investment_ledger_book_credit_total = get_all_data(6)
    @sys_user_worker, @sys_user_worker_ledger_book_debit, @sys_user_worker_ledger_book_credit, @sys_user_worker_ledger_book_debit_total, @sys_user_worker_ledger_book_credit_total = get_all_data(7)
    @sys_user_other, @sys_user_other_ledger_book_debit, @sys_user_other_ledger_book_credit, @sys_user_other_ledger_book_debit_total, @sys_user_other_ledger_book_credit_total = get_all_data(8)
    @sys_user_landlord, @sys_user_landlord_ledger_book_debit, @sys_user_landlord_ledger_book_credit, @sys_user_landlord_ledger_book_debit_total, @sys_user_landlord_ledger_book_credit_total = get_all_data(9)
    @sys_user_md_investment, @sys_user_md_investment_ledger_book_debit, @sys_user_md_investment_ledger_book_credit, @sys_user_md_investment_ledger_book_debit_total, @sys_user_md_investment_ledger_book_credit_total = get_all_data(10)

    @departments_for_staffs = Department.joins(staffs: :staff_ledger_books).includes(staffs: :staff_ledger_books)

    request.format = 'pdf'
    @time = Time.zone.now
    time = @time.strftime("%d")+' '+@time.strftime("%b")+' '+@time.strftime("%y")+' '+@time.strftime("at %I:%M %p")
    name = 'Trail Balance # '+time.to_s
    print_pdf(name,'pdf.html','A4')
  end

  def get_all_data(user_group)
    sys_users = SysUser.where(user_group: user_group).order('user_group asc', 'name asc')
    ledger_book_debit = LedgerBook.group('sys_user_id').sum(:debit)
    ledger_book_credit = LedgerBook.group('sys_user_id').sum(:credit)
    ledger_book_debit_total = LedgerBook.where('debit > 0').where(sys_user_id: sys_users.ids).sum(:debit)
    ledger_book_credit_total = LedgerBook.where('credit > 0').where(sys_user_id: sys_users.ids).sum(:credit)

    return sys_users, ledger_book_debit, ledger_book_credit, ledger_book_debit_total, ledger_book_credit_total
  end

  def get_recievable_data(user_group)
    sys_users = SysUser.where('balance < ? && user_group = ?', 0, user_group).order('user_group asc', 'name asc')
    ledger_book_debit = LedgerBook.group('sys_user_id').sum(:debit)
    ledger_book_credit = LedgerBook.group('sys_user_id').sum(:credit)
    ledger_book_debit_total = LedgerBook.where('debit > 0').where(sys_user_id: sys_users.ids).sum(:debit)
    ledger_book_credit_total = LedgerBook.where('credit > 0').where(sys_user_id: sys_users.ids).sum(:credit)

    return sys_users, ledger_book_debit, ledger_book_credit, ledger_book_debit_total, ledger_book_credit_total
  end

  def get_payable_data(user_group)
    sys_users = SysUser.where('balance > ? && user_group = ?', 0, user_group).order('user_group asc', 'name asc')
    ledger_book_debit = LedgerBook.group('sys_user_id').sum(:debit)
    ledger_book_credit = LedgerBook.group('sys_user_id').sum(:credit)
    ledger_book_debit_total = LedgerBook.where('debit > 0').where(sys_user_id: sys_users.ids).sum(:debit)
    ledger_book_credit_total = LedgerBook.where('credit > 0').where(sys_user_id: sys_users.ids).sum(:credit)

    return sys_users, ledger_book_debit, ledger_book_credit, ledger_book_debit_total, ledger_book_credit_total
  end

  def get_nil_data(user_group)
    sys_users = SysUser.where(balance: 0, user_group: user_group).order('user_group asc', 'name asc')
    ledger_book_debit = LedgerBook.group('sys_user_id').sum(:debit)
    ledger_book_credit = LedgerBook.group('sys_user_id').sum(:credit)
    ledger_book_debit_total = LedgerBook.where('debit > 0').where(sys_user_id: sys_users.ids).sum(:debit)
    ledger_book_credit_total = LedgerBook.where('credit > 0').where(sys_user_id: sys_users.ids).sum(:credit)

    return sys_users, ledger_book_debit, ledger_book_credit, ledger_book_debit_total, ledger_book_credit_total
  end

# trial balance partialy data start

  def trial_balance_users_payable
    @pos_setting=PosSetting.first
    @q = SysUser.where('balance > 0').order('user_group asc', 'name asc').ransack(params[:q])
    @sys_user_payable = @q.result
    @sys_user_payable_ledger_book_debit = LedgerBook.group('sys_user_id').sum(:debit)
    @sys_user_payable_ledger_book_credit = LedgerBook.group('sys_user_id').sum(:credit)
    @sys_user_payable_ledger_book_debit_total = LedgerBook.where('debit > 0').where(sys_user_id: @sys_user_payable.ids).sum(:debit)
    @sys_user_payable_ledger_book_credit_total = LedgerBook.where('credit > 0').where(sys_user_id: @sys_user_payable.ids).sum(:credit)

    respond_to do |format|
      format.js
    end
  end 

  def trial_balance_users_reciveable
    @q = SysUser.where('balance < 0').order('user_group asc', 'name asc').ransack(params[:q])
    @sys_user_receiveable = @q.result
    @sys_user_receiveable_ledger_book_debit = LedgerBook.group('sys_user_id').sum(:debit)
    @sys_user_receiveable_ledger_book_credit = LedgerBook.group('sys_user_id').sum(:credit)
    @sys_user_receiveable_ledger_book_debit_total = LedgerBook.where('debit > 0').where(sys_user_id: @sys_user_receiveable.ids).sum(:debit)
    @sys_user_receiveable_ledger_book_credit_total = LedgerBook.where('credit > 0').where(sys_user_id: @sys_user_receiveable.ids).sum(:credit)
    respond_to do |format|
      format.js
    end
  end

  def trial_balance_users_nill
    @q = SysUser.where(balance: [0,nil]).order('user_group asc', 'name asc').ransack(params[:q])
    @sys_user_nill = @q.result
    @sys_user_nill_ledger_book_debit = LedgerBook.group('sys_user_id').sum(:debit)
    @sys_user_nill_ledger_book_credit = LedgerBook.group('sys_user_id').sum(:credit)
    @sys_user_nill_ledger_book_debit_total = LedgerBook.where('debit > 0').where(sys_user_id: @sys_user_nill.ids).sum(:debit)
    @sys_user_nill_ledger_book_credit_total = LedgerBook.where('credit > 0').where(sys_user_id: @sys_user_nill.ids).sum(:credit)
    respond_to do |format|
      format.js
    end
  end
  def trial_balance_staffs_payable
    @all_user = SysUser.all
    @user_types = UserType.all
    @staff_names = Staff.all
    @sys_user_payable_group = SysUser.where('balance > 0').group(:user_group).sum(:balance)
    @sys_user_receiveable_group = SysUser.where('balance < 0').group(:user_group).sum(:balance)
    @departments = Department.all
    @q = Staff.where('balance>0').where(deleted: false).order('department_id asc', 'name asc').ransack(params[:q])

    @staff_payable = @q.result
    @staff_payable_group = Staff.joins(:department).where('balance>0').where(deleted: false).group('departments.title').sum(:balance)
    @credit_salary_list = SalaryDetail.joins(:staff).where('amount>0').outside_vouchers.where(daily_book_id: nil).where.not(id: Payment.where(paymentable_type:"SalaryDetail").pluck(:paymentable_id)).group('staffs.name').sum(:amount)
    @credit_salary = SalaryDetail.joins(:staff).where('amount>0').outside_vouchers.where(daily_book_id: nil).where.not(id: Payment.where(paymentable_type:"SalaryDetail").pluck(:paymentable_id)).sum(:amount).to_f
    @staff_payable_ledger_book_debit = StaffLedgerBook.group('staff_id').sum(:debit)
    @staff_payable_ledger_book_credit = StaffLedgerBook.group('staff_id').sum(:credit)
    @staff_payable_ledger_book_debit_total = StaffLedgerBook.where('debit > 0').where(staff_id: @staff_payable.ids).sum(:debit)
    @staff_payable_ledger_book_credit_total = StaffLedgerBook.where('credit > 0').where(staff_id: @staff_payable.ids).sum(:credit)
    respond_to do |format|
      format.js
    end
  end
  def trial_balance_staffs_reciveable
    @all_user = SysUser.all
    @user_types = UserType.all
    @staff_names = Staff.all
    @sys_user_payable_group = SysUser.where('balance > 0').group(:user_group).sum(:balance)
    @sys_user_receiveable_group = SysUser.where('balance < 0').group(:user_group).sum(:balance)
    @departments = Department.all
    @q = Staff.where('balance<0').where(deleted: false).order('department_id asc', 'name asc').ransack(params[:q])

    @staff_reciveable = @q.result
    @staff_reciveable_group = Staff.joins(:department).where('balance<0').where(deleted: false).group('departments.title').sum(:balance)
    @staff_reciveable_ledger_book_debit = StaffLedgerBook.group('staff_id').sum(:debit)
    @staff_reciveable_ledger_book_credit = StaffLedgerBook.group('staff_id').sum(:credit)
    @staff_reciveable_ledger_book_debit_total = StaffLedgerBook.where('debit > 0').where(staff_id: @staff_reciveable.ids).sum(:debit)
    @staff_reciveable_ledger_book_credit_total = StaffLedgerBook.where('credit > 0').where(staff_id: @staff_reciveable.ids).sum(:credit)
    respond_to do |format|
      format.js
    end
  end
  def trial_balance_staffs_nill
    @all_user = SysUser.all
    @user_types = UserType.all
    @staff_names = Staff.all
    @sys_user_payable_group = SysUser.where('balance > 0').group(:user_group).sum(:balance)
    @sys_user_receiveable_group = SysUser.where('balance < 0').group(:user_group).sum(:balance)
    @departments = Department.all
    @q = Staff.where(balance:0).where(deleted: false).order('department_id asc', 'name asc').ransack(params[:q])
    @staff_nill = @q.result
    @staff_nill_group=Staff.joins(:department).where(balance:0).where(deleted: false).group('departments.title').sum(:balance)
    @staff_nill_ledger_book_debit = StaffLedgerBook.group('staff_id').sum(:debit)
    @staff_nill_ledger_book_credit = StaffLedgerBook.group('staff_id').sum(:credit)
    @staff_nill_ledger_book_debit_total = StaffLedgerBook.where('debit > 0').where(staff_id: @staff_nill.ids).sum(:debit)
    @staff_nill_ledger_book_credit_total = StaffLedgerBook.where('credit > 0').where(staff_id: @staff_nill.ids).sum(:credit)
    respond_to do |format|
      format.js
    end
  end
  def trial_balance_accounts
    @all_user = SysUser.all
    @user_types = UserType.all
    @staff_names = Staff.all
    @sys_user_payable_group = SysUser.where('balance > 0').group(:user_group).sum(:balance)
    @sys_user_receiveable_group = SysUser.where('balance < 0').group(:user_group).sum(:balance)
    @departments = Department.all
    @q = Account.all.ransack(params[:q])
    @accounts = @q.result
    @account_debit = Payment.excluding_bill_accounts.joins(:account).group(:title).sum(:debit)
    @account_credit = Payment.excluding_bill_accounts.joins(:account).group(:title).sum(:credit)
    @account_debit_total = Payment.excluding_bill_accounts.joins(:account).sum(:debit)
    @account_credit_total = Payment.excluding_bill_accounts.joins(:account).sum(:credit)

    respond_to do |format|
      format.js
    end
  end
  def trial_balance_expense_reciveable
    @expense_total = ExpenseEntry.joins(:expense_type).sum(:amount)
    @expense_list = ExpenseEntry.joins(:expense_type).group('expense_types.id','expense_types.title').sum(:amount)

    @credit_expense = ExpenseEntry.joins(:payment).joins(:expense_type).group('expense_types.title').sum(:debit)
    @total_credit_expense = ExpenseEntry.joins(:payment).sum(:debit)

    respond_to do |format|
      format.js
    end
  end
  def trial_balance_purchase_reciveable
    @purchase_sale_detail_discount_list = Sale.where(kind: 'Sale').where.not(discount_price:[nil,0])
    @purchase_item_list = PurchaseItem.joins(:item).where(kind: 'Purchase').group('items.title').having('sum(total_cost_price)>0').sum(:total_cost_price)
    @purchase_item_total = PurchaseItem.joins(:item).where(kind: 'Purchase').sum(:total_cost_price)
    @purchase_product_list = PurchaseItem.joins(:product).where(kind: 'Purchase').group('products.title').having('sum(total_cost_price)>0').sum(:total_cost_price)
    @purchase_product_total = PurchaseItem.joins(:product).where(kind: 'Purchase').sum(:total_cost_price)
    respond_to do |format|
      format.js
    end
  end
  def trial_balance_sale_payable
    @sale_items_get = SaleItem.joins(:item).includes(:item , sale: [:ledger_book, :order]).select(:id,:total_sale_price,:item_id, :sale_id).where(kind: 'Sale').group_by{|i| i.item&.title }
    @sale_products_get = SaleItem.joins(:product).includes(:product , sale: [:ledger_book, :order]).select(:id,:total_sale_price,:product_id, :sale_id).where(kind: 'Sale').group_by{|i| i.product&.title }
    @sale_item_list = SaleItem.joins(:item).where(kind: 'Sale').group('items.title').having('sum(total_sale_price)>0').sum(:total_sale_price)
    @sale_item_total = SaleItem.joins(:item).where(kind: 'Sale').sum(:total_sale_price)
    @sale_product_list = SaleItem.joins(:product).where(kind: 'Sale').group('products.title').having('sum(total_sale_price)>0').sum(:total_sale_price)
    @sale_product_total = SaleItem.joins(:product).where(kind: 'Sale').sum(:total_sale_price)
    respond_to do |format|
      format.js
      format.html
    end
  end
  def trial_balance_salary
    @pos_type_batha = pos_type_batha
    if @pos_type_batha.present?
      @salary_detail_list = SalaryDetail.joins(staff: :department).where(comment:["Payment Credit",nil]).where.not('departments.id>=4').group('departments.title').sum(:amount)
      @salary_detail_kharkar    = SalaryDetail.joins(staff: :department).where(comment:["Payment Credit",nil]).where('khakar_credit>0').where.not('departments.id=4').sum(:khakar_credit)
      @salary_detail_total = SalaryDetail.joins(staff: :department).where(comment:["Payment Credit",nil]).where.not('departments.id>=4').sum(:amount)+SalaryDetail.joins(staff: :department).where(comment:["Payment Credit",nil]).where('khakar_credit>0').where.not('departments.id=4').sum(:khakar_credit)
      @khakar_salary_detail_list = SalaryDetail.joins(staff: :department).where(comment:["Payment Credit",nil]).where('khakar_credit>0').where.not('departments.id=4').group('departments.title').sum(:khakar_credit)
    else
      @salary_detail_list = SalaryDetail.joins(staff: :department).where(comment:["Payment Credit",nil]).where.not('departments.id=4').group('departments.title').sum(:amount)
      @salary_detail_kharkar    = SalaryDetail.joins(staff: :department).where(comment:["Payment Credit",nil]).where('khakar_credit>0').where.not('departments.id=4').sum(:khakar_credit)
      @salary_detail_total = SalaryDetail.joins(staff: :department).where(comment:["Payment Credit",nil]).where.not('departments.id=4').sum(:amount)+SalaryDetail.joins(staff: :department).where(comment:["Payment Credit",nil]).where('khakar_credit>0').where.not('departments.id=4').sum(:khakar_credit)
      @khakar_salary_detail_list = SalaryDetail.joins(staff: :department).where(comment:["Payment Credit",nil]).where('khakar_credit>0').where.not('departments.id=4').group('departments.title').sum(:khakar_credit)
    end
    respond_to do |format|
      format.js
    end
  end

  # trial balance partialy data end

  def day_check
    @users=VoucherQuery.headers.flat_map { |vouchers| vouchers.pluck(:user_name) }.uniq
    @pos_type_batha=pos_type_batha
    @products=Product.all
    @items=Item.all
    @created_at_gteq = DateTime.now-2000
    @created_at_lteq = DateTime.now
    if params[:q].present?
      @created_at_gteq = params[:q][:created_at_gteq] if params[:q][:created_at_gteq].present?
      @created_at_lteq = params[:q][:created_at_lteq] if params[:q][:created_at_lteq].present?
      params[:q][:created_at_lteq] = params[:q][:created_at_lteq].to_date.end_of_day if params[:q][:created_at_lteq].present?
      @title = params[:q][:purchase_sale_items_product_id_eq]
      @item_title = params[:q][:purchase_sale_items_item_id_eq]
      @name = params[:q][:sys_user_id_eq]
      @staff = params[:q][:staff_id_eq]
    end

    @orders=OrderQuery.models.flat_map(&:all)
    if params[:purchase_sale_details].present?
      if params[:sale].present?
        @q = Sale.includes(:sale_items).joins(:sale_items).where(kind: 'Sale').ransack(day_check_query('sale_items'))
        @k = Sale.includes(:sale_items).joins(:sale_items).where(kind: 'Sale').ransack(day_check_query('sale_items'))
      else
        @q = Purchase.includes(:purchase_items).joins(:purchase_items).where(kind: 'Purchase').ransack(day_check_query('purchase_items'))
        @k = Purchase.includes(:purchase_items).joins(:purchase_items).where(kind: 'Purchase').ransack(day_check_query('purchase_items'))
      end
    else
      if params[:sale].present?
        @q = Sale.includes(:sale_items).joins(:sale_items).where(kind: 'Sale').ransack(day_check_query('sale_items'))
        @k = Sale.includes(:sale_items).joins(:sale_items).where(kind: 'Sale').ransack(day_check_query('sale_items'))
      else
        @q = Purchase.includes(:purchase_items).joins(:purchase_items).where(kind: 'Purchase').ransack(day_check_query('purchase_items'))
        @k = Purchase.includes(:purchase_items).joins(:purchase_items).where(kind: 'Purchase').ransack(day_check_query('purchase_items'))
      end
      @accounts=Account.all
    end
      if @q.result.count > 0
        @q.sorts = 'id desc' if @q.sorts.empty?
      end
      purchase_sale_detail = @q.result
      purchase_sale_detail_k = @k.result.distinct.pluck(:id)
      @purchase_sale_details = purchase_sale_detail.page(params[:page]).per(100)
      @suppliers=SysUser.where(:user_group=>['Supplier','Both', 'Own'])
      @customers=SysUser.where(:user_group=>['Customer','Supplier','Both','Salesman'])
      @staffs=Staff.loader_active_staff
      @staffs=Staff.all if pos_setting_sys_type=="HousingScheme"
      @total_bil = @k.klass.where(id: purchase_sale_detail_k).sum(:total_bill)
      @total_am = @k.klass.where(id: purchase_sale_detail_k).sum(:amount)
      @total_dis=@k.klass.where(id: purchase_sale_detail_k).sum(:discount_price)
      if params[:purchase_submit].present? or params[:sale_submit].present?
        product_id= params[:q][:purchase_sale_items_product_product_id].present? ? params[:q][:purchase_sale_items_product_product_id] : @products
        @sys_users = SysUser.all
        sys_user_id = params[:q][:sys_user_id_eq].present? ? params[:q][:sys_user_id_eq] : @sys_users
        staff =  params[:q][:staff_id_eq] if params[:q][:staff_id_eq].present?
        user_name =  params[:q][:user_name_eq] if params[:q][:user_name_eq].present?
        if params[:sale_submit].present?
          if staff
            if user_name
              @products_sale_price = Sale.joins(sale_items: :product).where(kind: 'Sale').where('sale_items.product_id':product_id).where(sys_user_id: sys_user_id,  'sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,kind: 'Sale',staff_id: staff, user_name: user_name).group(:title).sum(:sale_price)
              @products_sale = Sale.joins(sale_items: :product).where(kind: 'Sale').where('sale_items.product_id':product_id).where(sys_user_id: sys_user_id,  'sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,kind: 'Sale',staff_id: staff, user_name: user_name).group(:title).sum(:total_sale_price)
              @products_count = Sale.joins(sale_items: :product).where(kind: 'Sale').where('sale_items.product_id':product_id).where(sys_user_id: sys_user_id, 'sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,kind: 'Sale',staff_id: staff, user_name: user_name).group(:title).sum('sale_items.quantity')
              @products_sale_total = Sale.joins(sale_items: :product).where(kind: 'Sale').where('sale_items.product_id':product_id).where(sys_user_id: sys_user_id, 'sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,kind: 'Sale',staff_id: staff, user_name: user_name).sum(:total_sale_price)
            else
              @products_sale_price = Sale.joins(sale_items: :product).where(kind: 'Sale').where('sale_items.product_id':product_id).where(sys_user_id: sys_user_id,  'sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,kind: 'Sale',staff_id: staff).group(:title).sum(:sale_price)
              @products_sale = Sale.joins(sale_items: :product).where(kind: 'Sale').where('sale_items.product_id':product_id).where(sys_user_id: sys_user_id,  'sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,kind: 'Sale',staff_id: staff).group(:title).sum(:total_sale_price)
              @products_count = Sale.joins(sale_items: :product).where(kind: 'Sale').where('sale_items.product_id':product_id).where(sys_user_id: sys_user_id, 'sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,kind: 'Sale',staff_id: staff).group(:title).sum('sale_items.quantity')
              @products_sale_total = Sale.joins(sale_items: :product).where(kind: 'Sale').where('sale_items.product_id':product_id).where(sys_user_id: sys_user_id, 'sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,kind: 'Sale',staff_id: staff).sum(:total_sale_price)
            end
          else
            if user_name
              @products_sale_price = Sale.joins(sale_items: :product).where(kind: 'Sale').where('sale_items.product_id':product_id).where(sys_user_id: sys_user_id,  'sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,kind: 'Sale', user_name: user_name).group(:title).sum(:sale_price)
              @products_sale = Sale.joins(sale_items: :product).where(kind: 'Sale').where('sale_items.product_id':product_id).where(sys_user_id: sys_user_id,  'sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,kind: 'Sale', user_name: user_name).group(:title).sum(:total_sale_price)
              @products_count = Sale.joins(sale_items: :product).where(kind: 'Sale').where('sale_items.product_id':product_id).where(sys_user_id: sys_user_id, 'sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,kind: 'Sale', user_name: user_name).group(:title).sum('sale_items.quantity')
              @products_sale_total = Sale.joins(sale_items: :product).where(kind: 'Sale').where('sale_items.product_id':product_id).where(sys_user_id: sys_user_id, 'sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,kind: 'Sale', user_name: user_name).sum(:total_sale_price)
            else
              @products_sale_price = Sale.joins(sale_items: :product).where(kind: 'Sale').where('sale_items.product_id':product_id).where(sys_user_id: sys_user_id,  'sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,kind: 'Sale').group(:title).sum(:sale_price)
              @products_sale = Sale.joins(sale_items: :product).where(kind: 'Sale').where('sale_items.product_id':product_id).where(sys_user_id: sys_user_id,  'sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,kind: 'Sale').group(:title).sum(:total_sale_price)
              @products_count = Sale.joins(sale_items: :product).where(kind: 'Sale').where('sale_items.product_id':product_id).where(sys_user_id: sys_user_id, 'sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,kind: 'Sale').group(:title).sum('sale_items.quantity')
              @products_sale_total = Sale.joins(sale_items: :product).where(kind: 'Sale').where('sale_items.product_id':product_id).where(sys_user_id: sys_user_id, 'sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,kind: 'Sale').sum(:total_sale_price)
            end
          end
          if user_name
            @product_carriage = Sale.joins(sale_items: :product).where(sys_user_id: sys_user_id,'sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,kind: 'Sale',staff_id: staff, user_name: user_name).sum(:carriage)
            @product_loading = Sale.joins(sale_items: :product).where(sys_user_id: sys_user_id,'sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,kind: 'Sale',staff_id: staff, user_name: user_name).sum(:loading)
          else
            @product_carriage = Sale.joins(sale_items: :product).where(sys_user_id: sys_user_id,'sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,kind: 'Sale',staff_id: staff).sum(:carriage)
            @product_loading = Sale.joins(sale_items: :product).where(sys_user_id: sys_user_id,'sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,kind: 'Sale',staff_id: staff).sum(:loading)
          end
        else
          # @products_sale =  PurchaseSaleItem.joins(:product).where(product_id:product_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day).group(:title).sum(:total_cost_price)0
          # @products_sale_total =  PurchaseSaleItem.joins(:product).where(product_id:product_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day).sum(:total_cost_price)
          # @products_count = PurchaseSaleItem.joins(:product).where(product_id:product_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "Purchase").group(:title).sum('purchase_sale_items.quantity')
          if user_name
            @products_sale_price = Purchase.joins(purchase_items: :product).where('purchase_items.product_id':product_id).where(sys_user_id: sys_user_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,kind: 'Purchase',staff_id: staff, user_name: user_name).group(:title).sum(:cost_price)
            @products_sale = Purchase.joins(purchase_items: :product).where('purchase_items.product_id':product_id).where(sys_user_id: sys_user_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,kind: 'Purchase',staff_id: staff, user_name: user_name).group(:title).sum(:total_cost_price)
            @products_count = Purchase.joins(purchase_items: :product).where('purchase_items.product_id':product_id).where(sys_user_id: sys_user_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,kind: 'Purchase',staff_id: staff, user_name: user_name).group(:title).sum('purchase_items.quantity')
            @products_sale_total = Purchase.joins(purchase_items: :product).where('purchase_items.product_id':product_id).where(sys_user_id: sys_user_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,kind: 'Purchase',staff_id: staff, user_name: user_name).sum(:total_cost_price)
            @product_carriage = Purchase.where(sys_user_id: sys_user_id,created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,kind: 'Purchase',staff_id: staff, user_name: user_name).sum(:carriage)
            @product_loading = Purchase.where(sys_user_id: sys_user_id,created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,kind: 'Purchase',staff_id: staff, user_name: user_name).sum(:loading)
          else
            @products_sale_price = Purchase.joins(purchase_items: :product).where('purchase_items.product_id':product_id).where(sys_user_id: sys_user_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,kind: 'Purchase',staff_id: staff).group(:title).sum(:cost_price)
            @products_sale = Purchase.joins(purchase_items: :product).where('purchase_items.product_id':product_id).where(sys_user_id: sys_user_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,kind: 'Purchase',staff_id: staff).group(:title).sum(:total_cost_price)
            @products_count = Purchase.joins(purchase_items: :product).where('purchase_items.product_id':product_id).where(sys_user_id: sys_user_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,kind: 'Purchase',staff_id: staff).group(:title).sum('purchase_items.quantity')
            @products_sale_total = Purchase.joins(purchase_items: :product).where('purchase_items.product_id':product_id).where(sys_user_id: sys_user_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,kind: 'Purchase',staff_id: staff).sum(:total_cost_price)
            @product_carriage = Purchase.where(sys_user_id: sys_user_id,created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,kind: 'Purchase',staff_id: staff).sum(:carriage)
            @product_loading = Purchase.where(sys_user_id: sys_user_id,created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,kind: 'Purchase',staff_id: staff).sum(:loading)
          end
        end
        if params[:purchase_submit] == "Total Purchase PDF A4" or params[:sale_submit] == "Total Sale PDF A4"
          respond_to do |format|
            request.format = 'pdf'
            format.html
            format.pdf do
              @pos_setting=PosSetting.first
              render pdf: "Day-Out",
              layout: 'pdf.html',
              page_size: 'A4',
              margin_top: '0',
              margin_right: '0',
              margin_bottom: '0',
              margin_left: '0',
              footer:  {             # optional, use 'pdf_plain' for a pdf_plain.html.pdf.erb file, defaults to main layout
                right: '[page] of [topage]'},
              encoding: "UTF-8",
              show_as_html: (params[:debug].present? || false)
            end
          end
        else
          respond_to do |format|
            request.format = 'pdf'
            format.html
            format.pdf do
              @pos_setting=PosSetting.first
              render pdf: "Day-Out",
              layout: 'pdf.html',
              page_size: 'A8',
              margin_top: '0',
              margin_right: '0',
              margin_bottom: '0',
              margin_left: '0',
              encoding: "UTF-8",
              show_as_html: true
            end
          end
        end
      end
      if params[:submit_pdf_staff_without].present? or params[:submit_pdf_staff_without].present? or params[:email].present?
        product_id= params[:q][:purchase_sale_items_product_product_id].present? ? params[:q][:purchase_sale_items_product_product_id] : @products
        @sys_users = SysUser.all
        sys_user_id = params[:q][:sys_user_id_eq].present? ? params[:q][:sys_user_id_eq] : @sys_users
        user_name =  params[:q][:user_name_eq] if params[:q][:user_name_eq].present?
        if params[:submit_pdf_staff_without].present? or params[:email].present?
          if staff
            if user_name
              @products_sale_price =  SaleItem.joins(:sale,:product).where(product_id:product_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,kind: 'Sale','sales.staff_id': staff, 'sales.user_name': user_name).group(:title).sum(:sale_price)
              @products_sale =  SaleItem.joins(:sale,:product).where(product_id:product_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,kind: 'Sale','sales.staff_id': staff, 'sales.user_name': user_name).group(:title).sum(:total_sale_price)
              @products_count = SaleItem.joins(:sale,:product).where(product_id:product_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,kind: 'Sale','sales.staff_id': staff, 'sales.user_name': user_name).group(:title).sum('sale_items.quantity')
              @products_group = Sale.joins(sale_items: :product).where(sys_user_id: sys_user_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,kind: 'Sale',staff_id: staff, user_name: user_name).group(:title).sum('sale_items.quantity')
              @products_group_count = Sale.joins(sale_items: :product).where(sys_user_id: sys_user_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,kind: 'Sale',staff_id: staff, user_name: user_name).sum('sale_items.quantity')
            else
              @products_sale_price =  SaleItem.joins(:sale,:product).where(product_id:product_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,kind: 'Sale','sales.staff_id': staff).group(:title).sum(:sale_price)
              @products_sale =  SaleItem.joins(:sale,:product).where(product_id:product_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,kind: 'Sale','sales.staff_id': staff).group(:title).sum(:total_sale_price)
              @products_count = SaleItem.joins(:sale,:product).where(product_id:product_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,kind: 'Sale','sales.staff_id': staff).group(:title).sum('sale_items.quantity')
              @products_group = Sale.joins(sale_items: :product).where(sys_user_id: sys_user_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,kind: 'Sale',staff_id: staff).group(:title).sum('sale_items.quantity')
              @products_group_count = Sale.joins(sale_items: :product).where(sys_user_id: sys_user_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,kind: 'Sale',staff_id: staff).sum('sale_items.quantity')
            end
          else
            if user_name
              @products_sale_price =  SaleItem.joins(:sale,:product).where(product_id:product_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,kind: 'Sale', 'sales.user_name': user_name).group(:title).sum(:sale_price)
              @products_sale =  SaleItem.joins(:sale,:product).where(product_id:product_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,kind: 'Sale', 'sales.user_name': user_name).group(:title).sum(:total_sale_price)
              @products_count = SaleItem.joins(:sale,:product).where(product_id:product_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,kind: 'Sale', 'sales.user_name': user_name).group(:title).sum('sale_items.quantity')
              @products_group = Sale.joins(sale_items: :product).where(sys_user_id: sys_user_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,kind: 'Sale', user_name: user_name).group(:title).sum('sale_items.quantity')
              @products_group_count = Sale.joins(sale_items: :product).where(sys_user_id: sys_user_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,kind: 'Sale', user_name: user_name).sum('sale_items.quantity')
            else
              @products_sale_price =  SaleItem.joins(:sale,:product).where(product_id:product_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,kind: 'Sale').group(:title).sum(:sale_price)
              @products_sale =  SaleItem.joins(:sale,:product).where(product_id:product_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,kind: 'Sale').group(:title).sum(:total_sale_price)
              @products_count = SaleItem.joins(:sale,:product).where(product_id:product_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,kind: 'Sale').group(:title).sum('sale_items.quantity')
              @products_group = Sale.joins(sale_items: :product).where(sys_user_id: sys_user_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,kind: 'Sale').group(:title).sum('sale_items.quantity')
              @products_group_count = Sale.joins(sale_items: :product).where(sys_user_id: sys_user_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,kind: 'Sale').sum('sale_items.quantity')
            end
          end
        else
          if staff
            if user_name
              @products_sale_price =  PurchaseItem.joins(:product).where(product_id:product_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,'purchases.staff_id': staff).group(:title).sum(:cost_price)
              @products_sale =  PurchaseItem.joins(:product).where(product_id:product_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,'purchases.staff_id': staff).group(:title).sum(:total_cost_price)
              @products_sale_total =  PurchaseItem.joins(:product).where(product_id:product_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,'purchases.staff_id': staff).sum(:total_cost_price)
              @products_count = PurchaseItem.joins(:product).where(product_id:product_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,kind: 'Purchase','purchases.staff_id': staff).group(:title).sum('purchase_items.quantity')
            else
              @products_sale_price =  PurchaseItem.joins(:product).where(product_id:product_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,'purchases.staff_id': staff).group(:title).sum(:cost_price)
              @products_sale =  PurchaseItem.joins(:product).where(product_id:product_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,'purchases.staff_id': staff).group(:title).sum(:total_cost_price)
              @products_sale_total =  PurchaseItem.joins(:product).where(product_id:product_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,'purchases.staff_id': staff).sum(:total_cost_price)
              @products_count = PurchaseItem.joins(:product).where(product_id:product_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,kind: 'Purchase','purchases.staff_id': staff).group(:title).sum('purchase_items.quantity')
            end
          else
            if user_name
              @products_sale_price =  PurchaseItem.joins(:product).where(product_id:product_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day).group(:title).sum(:cost_price)
              @products_sale =  PurchaseItem.joins(:product).where(product_id:product_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day).group(:title).sum(:total_cost_price)
              @products_sale_total =  PurchaseItem.joins(:product).where(product_id:product_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day).sum(:total_cost_price)
              @products_count = PurchaseItem.joins(:product).where(product_id:product_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,kind: 'Purchase').group(:title).sum('purchase_items.quantity')
            else
              @products_sale_price =  PurchaseItem.joins(:product).where(product_id:product_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day).group(:title).sum(:cost_price)
              @products_sale =  PurchaseItem.joins(:product).where(product_id:product_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day).group(:title).sum(:total_cost_price)
              @products_sale_total =  PurchaseItem.joins(:product).where(product_id:product_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day).sum(:total_cost_price)
              @products_count = PurchaseItem.joins(:product).where(product_id:product_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,kind: 'Purchase').group(:title).sum('purchase_items.quantity')
            end
          end
        end
        if params[:email].present?
          @pos_setting=PosSetting.first
          @purchase_sale_details_pdf = @q.result
          @pdf_sale=render_to_string(:pdf => "Sale Detail Full",:template => 'layouts/index_batha.pdf.erb',:filename => 'Sale Detail')
          @pdf_index=render_to_string(:pdf => "Sale Detail Short",:template => 'purchase_sale_details/index.pdf.erb',:filename => 'Totay Short Sale Detail')
        else
          respond_to do |format|
            request.format = 'pdf'
            format.html
            format.pdf do
              @pos_setting=PosSetting.first
              @purchase_sale_details_pdf = @q.result
              render pdf: "index_batha",
              layout: 'index_batha.pdf',
              page_size: 'A4',
              margin_top: '0',
              margin_right: '0',
              margin_bottom: '0',
              margin_left: '0',
              footer:  {             # optional, use 'pdf_plain' for a pdf_plain.html.pdf.erb file, defaults to main layout
                right: '[page] of [topage]'},
              encoding: "UTF-8",
              show_as_html: (params[:debug].present? || false)
            end
          end
        end

      end
  end

  def day_out_report
    @departments=Department.all
    @raw_products = RawProduct.all
    @book_date_gteq = DateTime.now
    @book_date_lteq = DateTime.now
    @departments=Department.all
    @raw_products = RawProduct.all



    if params[:q].present?
      @department = params[:q][:department_id]
      @book_date_gteq = params[:q][:book_date_gteq] if params[:q][:book_date_gteq].present?
      @book_date_lteq = params[:q][:book_date_lteq] if params[:q][:book_date_lteq].present?
    end

    # Sale Sum Data
    @products_sale_price = Sale.joins(sale_items: :product).where(kind: 'Sale').where('sale_items.created_at': @book_date_gteq.to_date.beginning_of_day..@book_date_lteq.to_date.end_of_day).group(:title).sum('(sale_price/sale_items.quantity)*100')
    @products_sale = Sale.joins(sale_items: :product).where(kind: 'Sale').where('sale_items.created_at': @book_date_gteq.to_date.beginning_of_day..@book_date_lteq.to_date.end_of_day).group(:title).sum(:total_sale_price)
    @products_sale_count = Sale.joins(sale_items: :product).where(kind: 'Sale').where('sale_items.created_at': @book_date_gteq.to_date.beginning_of_day..@book_date_lteq.to_date.end_of_day).group(:title).sum('sale_items.quantity')
    @products_sale_total = Sale.joins(sale_items: :product).where(kind: 'Sale').where('sale_items.created_at': @book_date_gteq.to_date.beginning_of_day..@book_date_lteq.to_date.end_of_day).sum(:total_sale_price)

    @product_sale_carriage = Sale.joins(sale_items: :product).where('sale_items.created_at': @book_date_gteq.to_date.beginning_of_day..@book_date_lteq.to_date.end_of_day,kind: 'Sale').sum(:carriage)
    @product_sale_loading = Sale.joins(sale_items: :product).where('sale_items.created_at': @book_date_gteq.to_date.beginning_of_day..@book_date_lteq.to_date.end_of_day,kind: 'Sale').sum(:loading)

    # Purchase Sum Data Product
    @products_purchase_price = Purchase.joins(purchase_items: :product).where(kind: 'Purchase').where('purchase_items.created_at': @book_date_gteq.to_date.beginning_of_day..@book_date_lteq.to_date.end_of_day,kind: 'Purchase').group(:title).sum('(cost_price/purchase_items.quantity)*100')
    @products_purchase = Purchase.joins(purchase_items: :product).where(kind: 'Purchase').where('purchase_items.created_at': @book_date_gteq.to_date.beginning_of_day..@book_date_lteq.to_date.end_of_day,kind: 'Purchase').group(:title).sum(:total_cost_price)
    @products_purchase_count = Purchase.joins(purchase_items: :product).where(kind: 'Purchase').where('purchase_items.created_at': @book_date_gteq.to_date.beginning_of_day..@book_date_lteq.to_date.end_of_day,kind: 'Purchase').group(:title).sum('purchase_items.quantity')
    @products_purchase_total = Purchase.joins(purchase_items: :product).where(kind: 'Purchase').where('purchase_items.created_at': @book_date_gteq.to_date.beginning_of_day..@book_date_lteq.to_date.end_of_day,kind: 'Purchase').sum(:total_cost_price)

    @product_purchase_carriage = Purchase.joins(purchase_items: :product).where('purchase_items.created_at': @book_date_gteq.to_date.beginning_of_day..@book_date_lteq.to_date.end_of_day,kind: 'Purchase').sum(:carriage)
    @product_purchase_loading = Purchase.joins(purchase_items: :product).where('purchase_items.created_at': @book_date_gteq.to_date.beginning_of_day..@book_date_lteq.to_date.end_of_day,kind: 'Purchase').sum(:loading)

    # Purchase Sum Data Item
    @items_purchase_price = Purchase.joins(purchase_items: :item).where(kind: 'Purchase').where('purchase_items.created_at': @book_date_gteq.to_date.beginning_of_day..@book_date_lteq.to_date.end_of_day).group(:title).sum('(cost_price/purchase_items.quantity)*100')
    @items_purchase = Purchase.joins(purchase_items: :item).where(kind: 'Purchase').where('purchase_items.created_at': @book_date_gteq.to_date.beginning_of_day..@book_date_lteq.to_date.end_of_day).group(:title).sum(:total_cost_price)
    @items_purchase_count = Purchase.joins(purchase_items: :item).where(kind: 'Purchase').where('purchase_items.created_at': @book_date_gteq.to_date.beginning_of_day..@book_date_lteq.to_date.end_of_day).group(:title).sum('purchase_items.quantity')
    @items_purchase_total = Purchase.joins(purchase_items: :item).where(kind: 'Purchase').where('purchase_items.created_at': @book_date_gteq.to_date.beginning_of_day..@book_date_lteq.to_date.end_of_day).sum(:total_cost_price)

    @product_purchase_carriage = Purchase.joins(purchase_items: :item).where('purchase_items.created_at': @book_date_gteq.to_date.beginning_of_day..@book_date_lteq.to_date.end_of_day,kind: 'Purchase').sum(:carriage)
    @product_purchase_loading = Purchase.joins(purchase_items: :item).where('purchase_items.created_at': @book_date_gteq.to_date.beginning_of_day..@book_date_lteq.to_date.end_of_day,kind: 'Purchase').sum(:loading)

    #Expense Sum Data
    @expense_entries = ExpenseEntry.joins(:expense_type).where(created_at: @book_date_gteq.to_date.beginning_of_day..@book_date_lteq.to_date.end_of_day).group(:title).sum(:amount)
    @expense_total = ExpenseEntry.where(created_at: @book_date_gteq.to_date.beginning_of_day..@book_date_lteq.to_date.end_of_day).sum(:amount)

    #LedgerBook Sum Data
    @ledger_book_debit = LedgerBook.where(created_at: @book_date_gteq.to_date.beginning_of_day..@book_date_lteq.to_date.end_of_day).group(:sys_user).sum(:debit)
    @ledger_book_credit = LedgerBook.where(created_at: @book_date_gteq.to_date.beginning_of_day..@book_date_lteq.to_date.end_of_day).group(:sys_user).sum(:credit)
    @ledger_book_total_debit = LedgerBook.where(created_at: @book_date_gteq.to_date.beginning_of_day..@book_date_lteq.to_date.end_of_day).sum(:debit)
    @ledger_book_total_credit = LedgerBook.where(created_at: @book_date_gteq.to_date.beginning_of_day..@book_date_lteq.to_date.end_of_day).sum(:credit)

    #StaffBook Sum Data
    @staff_ledger_book_debit = StaffLedgerBook.where(created_at: @book_date_gteq.to_date.beginning_of_day..@book_date_lteq.to_date.end_of_day).group(:staff).sum(:debit)
    @staff_ledger_book_credit = StaffLedgerBook.where(created_at: @book_date_gteq.to_date.beginning_of_day..@book_date_lteq.to_date.end_of_day).group(:staff).sum(:credit)
    @staff_ledger_book_total_debit = StaffLedgerBook.where(created_at: @book_date_gteq.to_date.beginning_of_day..@book_date_lteq.to_date.end_of_day).sum(:debit)
    @staff_ledger_book_total_credit = StaffLedgerBook.where(created_at: @book_date_gteq.to_date.beginning_of_day..@book_date_lteq.to_date.end_of_day).sum(:credit)
    @q = Product.ransack(params[:q])
    if pos_type_batha.present?
      @s = DailyBook.includes(:salary_details).where(book_date: @book_date_gteq.to_date.beginning_of_day..@book_date_lteq.to_date.end_of_day,department_id: @departments.first.id).ransack()
      @k = DailyBook.includes(:salary_details).where(created_at: @book_date_gteq.to_date.beginning_of_day..@book_date_lteq.to_date.end_of_day,department_id: @departments.second.id).ransack()
      @p = ProductionCycle.includes(:production_blocks).where('production_blocks.date': @book_date_gteq.to_date.beginning_of_day..@book_date_lteq.to_date.end_of_day,status:"bhari").ransack()
      @j = ProductionCycle.includes(:production_blocks).where('production_blocks.date': @book_date_gteq.to_date.beginning_of_day..@book_date_lteq.to_date.end_of_day,status:"jalai").ransack()
      @n = ProductionCycle.joins(:production_blocks).where(start_date: @book_date_gteq.to_date.beginning_of_day..@book_date_lteq.to_date.end_of_day,status:"nakasi").ransack()

      if @s.result.count > 0
        @s.sorts = 'id desc' if @s.sorts.empty?
      end
      if @j.result.count > 0
        @j.sorts = 'date desc' if @j.sorts.empty?
      end

      if @q.result.count > 0
        @q.sorts = 'book_date desc' if @q.sorts.empty?
      end
      if @k.result.count > 0
        @k.sorts = 'created_at desc' if @k.sorts.empty?
      end
      if @n.result.count > 0
        @n.sorts = 'date desc' if @n.sorts.empty?
      end

      @daily_books = @s.result
      @khakar_daily_books = @k.result
      @production_cycles = @p.result
      @jalai_production_cycles = @j.result(distinct: true)
      @nkasi_production_cycles = @n.result(distinct: true)

      #Pather Sum Data
      @daily_book_salary_details_raw_quantity = @daily_books.sum('salary_details.raw_quantity')
      @daily_book_salary_details_f99_raw_quantity = @daily_books.where('salary_details.raw_product_id': RawProduct.first).sum('salary_details.raw_quantity')
      @daily_book_salary_details_tile_raw_quantity = @daily_books.where('salary_details.raw_product_id': RawProduct.second).sum('salary_details.raw_quantity')
      @daily_book_salary_details_f99_quantity = @daily_books.where('salary_details.raw_product_id': RawProduct.first).sum('salary_details.quantity')
      @daily_book_salary_details_tile_quantity = @daily_books.where('salary_details.raw_product_id': RawProduct.second).sum('salary_details.quantity')
      @daily_book_salary_details_quantity = @daily_books.sum('salary_details.quantity')

      #Kharkar Sum Data
      @salary_details_khakar_quantity_from_pather =  @khakar_daily_books.where.not('salary_details.staff_pathera_id': nil).pluck(:khakar_quanity)
      @salary_details_khakar_quantity_from_stock = @khakar_daily_books.where('salary_details.staff_pathera_id': nil).pluck(:khakar_quanity)
      @salary_details_khakar_f99_raw_quantity=@khakar_daily_books.where('salary_details.raw_product_id': RawProduct.first).pluck(:khakar_quanity)
      @salary_details_khakar_tile_raw_quantity=@khakar_daily_books.where('salary_details.raw_product_id': RawProduct.second).pluck(:khakar_quanity)
      @daily_book_salary_details_khakar_raw_quantity=@khakar_daily_books.pluck(:khakar_quanity)
      @daily_book_salary_details_khakar_quantity=@khakar_daily_books.sum(:khakar_quanity)
      @salary_details_pather_remaning_quanity_bhari=@khakar_daily_books.where('salary_details.transaction_location': :bhari).pluck(:khakar_remaning)
      @salary_details_pather_remaning_quanity_stock=@khakar_daily_books.where('salary_details.transaction_location': :bhari).pluck(:khakar_remaning)
      @salary_details_pather_remaning_quanity_chapa=@khakar_daily_books.where('salary_details.transaction_location': :bhari).pluck(:khakar_remaning)
      @daily_book_salary_details_quantity_rate=@khakar_daily_books.pluck(:khakar_wast)

      #bhari Sum Data
      @production_blocks_bricks_quantity = @production_cycles.sum('production_blocks.bricks_quantity')
      @production_blocks_tiles_quantity  = @production_cycles.sum('production_blocks.tiles_quantity')
      @production_blocks_chamber  = @production_cycles.count('production_blocks.id')

      #jalai Sum Data
      @lines=@jalai_production_cycles.sum(:lines).to_i

      @total_bricks=@jalai_production_cycles.sum(:total_bricks).to_i

      @total_cost=@jalai_production_cycles.sum(:total_cost).to_f.round(2)

      @cost_per_line=@jalai_production_cycles.sum(:cost_per_line).to_f.round(2)

      @per_thousand_product_cost=@jalai_production_cycles.sum(:per_thousand_product_cost).to_f.round(2)

      @per_product_cost=@jalai_production_cycles.sum(:per_product_cost).to_f.round(2)

      @total_item_quantity=@jalai_production_cycles.sum(:total_item_quantity).to_f.round(2)

      @item_quantity_per_line=@jalai_production_cycles.sum(:item_quantity_per_line).to_f.round(2)

      @per_ton_bricks=@jalai_production_cycles.sum(:per_ton_bricks).to_f.round(2)

      (@total_item_quantity/@total_bricks).to_f.round(2)
    end

  end

  def chart
    # @expense_by_month = Hash.new
    # @expense_types = ExpenseType.order(:title).pluck(:title)
    # @total_expense_year_month = ExpenseEntry.order(:created_at).group_by { |m| m.created_at.strftime("%m/%Y") }
    # @expense_by_year_month = ExpenseEntry.joins(:expense_type).group('YEAR(expense_entries.created_at)').group('MONTH(expense_entries.created_at)').group(:title).order('2 ASC, 3 ASC, 4 ASC').sum(:amount)
    # @total_expense_year_month.each do |ym|
    #   month = ym.first.split('/').first.to_i
    #   year = ym.first.split('/').second.to_i
    #   @expense_by_month[[year,month]] = @expense_by_year_month.select{|t| t[0] == year && t[1] == month}
    # end

    if params[:from].present?
      @paid_to_month = params[:from][:month].present? ? params[:from][:month].to_i : Date.today.month
      @paid_to_year =  params[:from][:year].present? ? params[:from][:year].to_i : Date.today.year
      months = 12
    else
      @paid_to_month = Date.today.month
      @paid_to_year = Date.today.year
      oldest_expense = Expense.order(:created_at)&.first&.created_at&.strftime("%Y").to_i
      oldest_month = oldest_expense == 0 ? @paid_to_year : oldest_expense
      oldest_expense_entry = ExpenseEntry.order(:created_at)&.first&.created_at&.strftime("%Y").to_i
      oldest_month = oldest_expense_entry == 0 ? @paid_to_year : oldest_expense_entry
      oldest_investment = Investment.order(:created_at)&.first&.created_at&.strftime("%Y").to_i
      oldest_month = oldest_investment == 0 ? @paid_to_year : oldest_investment
      oldest_purchase_sale_detail = VoucherQuery.headers.filter_map { |vouchers| vouchers.minimum(:created_at) }.min&.strftime("%Y").to_i
      oldest_month = oldest_purchase_sale_detail == 0 ? @paid_to_year : oldest_purchase_sale_detail
      oldest_salary = Salary.order(:created_at)&.first&.created_at&.strftime("%Y").to_i
      oldest_month = oldest_salary == 0 ? @paid_to_year : oldest_salary
      months = Date.today.year-oldest_month
      months = (months+1)*12
    end
    @account_list=Account.all
    @accounts = Hash.new
    @suppliers=SysUser.where(:user_group=>['Supplier','Both']).ransack(params[:q]).result
    (1..months).each do |i|
      @paid_to_month == 0 ? @paid_to_month = 12 : @paid_to_month
      @accounts[[Date::ABBR_MONTHNAMES[@paid_to_month],@paid_to_year]] =
      Expense.where("extract(month from created_at)=? AND extract(year from created_at) = ?", @paid_to_month, @paid_to_year).group(:account_id).sum(:expense),
      ExpenseEntry.where("extract(month from expense_entries.created_at)=? AND extract(year from expense_entries.created_at) = ?", @paid_to_month, @paid_to_year).group(:account_id).sum(:amount),
      Investment.where("extract(month from created_at)=? AND extract(year from created_at) = ?", @paid_to_month, @paid_to_year).group(:account_id).sum(:debit),
      Purchase.where("extract(month from created_at)=? AND extract(year from created_at) = ?", @paid_to_month, @paid_to_year).where(kind: 'Purchase').where(sys_user_id: @suppliers).group(:account_id).sum(:total_bill),
      Salary.where("extract(month from created_at)=? AND extract(year from created_at) = ?", @paid_to_month, @paid_to_year).group(:account_id).sum(:paid_salary),
      Salary.where("extract(month from created_at)=? AND extract(year from created_at) = ?", @paid_to_month, @paid_to_year).group(:account_id).sum(Salary.advance_paid_sql)
      @paid_to_month = @paid_to_month - 1
      @paid_to_month == 0 ? @paid_to_year = @paid_to_year-1 : @paid_to_year
    end
    @total_fee_without = Staff.sum(:monthly_salary)
    @collected_fee = Salary.where("extract(month from created_at)=? AND extract(year from created_at) = ?", @paid_to_month, @paid_to_year).sum(:paid_salary)
    @expected_exp = Staff.all.sum(:monthly_salary)
    @actual_exp = Salary.where("extract(month from created_at)=? AND extract(year from created_at) = ?", @paid_to_month, @paid_to_year).sum(:paid_salary)+
    Expense.where("extract(month from created_at)=? AND extract(year from created_at) = ?", @paid_to_month, @paid_to_year).sum(:expense)
    if params[:from].present?
      @paid_to_month = params[:from][:month].present? ? params[:from][:month].to_i : Date.today.month
      @paid_to_year =  params[:from][:year].present? ? params[:from][:year].to_i : Date.today.year
    else
      @paid_to_month = Date.today.month
      @paid_to_year = Date.today.year
    end
    @revenue=Hash.new
    (1..months).each do |i|
      @paid_to_month == 0 ? @paid_to_month = 12 : @paid_to_month
      @revenue[[Date::ABBR_MONTHNAMES[@paid_to_month],@paid_to_year]] =
      Sale.where("extract(month from created_at)=? AND extract(year from created_at) = ?",@paid_to_month, @paid_to_year).where(kind: 'Sale').sum(:total_bill),
      DailySale.where("extract(month from created_at)=? AND extract(year from created_at) = ?", @paid_to_month, @paid_to_year).sum(:cash_out)
      @paid_to_month = @paid_to_month - 1
      @paid_to_month == 0 ? @paid_to_year = @paid_to_year-1 : @paid_to_year
    end
    @revenue=@revenue.to_a.reverse.to_h

    if params[:from].present?
      @paid_to_month = params[:from][:month].present? ? params[:from][:month].to_i : Date.today.month
      @paid_to_year =  params[:from][:year].present? ? params[:from][:year].to_i : Date.today.year
    else
      @paid_to_month = Date.today.month
      @paid_to_year = Date.today.year
    end
    @expense=Hash.new
    (1..months).each do |i|
      @paid_to_month == 0 ? @paid_to_month = 12 : @paid_to_month
      @expense[[Date::ABBR_MONTHNAMES[@paid_to_month],@paid_to_year]] =
      Salary.where("extract(month from created_at)=? AND extract(year from created_at) = ?", @paid_to_month, @paid_to_year).sum(Salary.advance_paid_sql)+
      Salary.where("extract(month from created_at)=?  AND extract(year from created_at) = ?", @paid_to_month, @paid_to_year).sum(:paid_salary)+
      Expense.where("extract(month from created_at)=?  AND extract(year from created_at) = ?", @paid_to_month, @paid_to_year).sum(:expense)+
      Purchase.where("extract(month from created_at)=?  AND extract(year from created_at) = ?", @paid_to_month, @paid_to_year).where(kind: 'Purchase').where(sys_user_id: @suppliers).sum(:total_bill)
      @paid_to_month = @paid_to_month - 1
      @paid_to_month == 0 ? @paid_to_year = @paid_to_year-1 : @paid_to_year
    end
    @expense=@expense.to_a.reverse.to_h
    if params[:from].present?
      @paid_to_month = params[:from][:month].present? ? params[:from][:month].to_i : Date.today.month
      @paid_to_year =  params[:from][:year].present? ? params[:from][:year].to_i : Date.today.year
    else
      @paid_to_month = Date.today.month
      @paid_to_year = Date.today.year
    end
    @investment=Hash.new
    (1..months).each do |i|
      @paid_to_month == 0 ? @paid_to_month = 12 : @paid_to_month
      @investment[[Date::ABBR_MONTHNAMES[@paid_to_month],@paid_to_year]] = Investment.where("extract(month from created_at)=? AND extract(year from created_at) = ?", @paid_to_month, @paid_to_year).sum(:debit)
      @paid_to_month = @paid_to_month - 1
      @paid_to_month == 0 ? @paid_to_year = @paid_to_year-1 : @paid_to_year
    end
    @investment=@investment.to_a.reverse.to_h

    if params[:from].present?
      @paid_to_month = params[:from][:month].present? ? params[:from][:month].to_i : Date.today.month
      @paid_to_year =  params[:from][:year].present? ? params[:from][:year].to_i : Date.today.year
    else
      @paid_to_month = Date.today.month
      @paid_to_year = Date.today.year
    end
    @expense_by_type=Hash.new
    @expense_by_type_month=Array.new
    @total_salary=0
    @purchase_sale_detail=0
    @investment_month=0
    (1..months).each do |i|
      @paid_to_month == 0 ? @paid_to_month = 12 : @paid_to_month
      total_salary = Salary.where("extract(month from created_at)=? AND extract(year from created_at) = ?", @paid_to_month, @paid_to_year).sum(:paid_salary)+Salary.where("extract(month from created_at)=? AND extract(year from created_at) = ?", @paid_to_month, @paid_to_year).sum(Salary.advance_paid_sql)
      purchase_sale_detail = Purchase.where("extract(month from created_at)=? AND extract(year from created_at) = ?", @paid_to_month, @paid_to_year).where(kind: 'Purchase').where(sys_user_id: @suppliers).sum(:total_bill)
      investment=Investment.where("extract(month from created_at)=? AND extract(year from created_at) = ?", @paid_to_month, @paid_to_year).sum(:debit)
      @total_salary=@total_salary+total_salary
      @investment_month=@investment_month+investment
      @purchase_sale_detail=@purchase_sale_detail+purchase_sale_detail
      @expense_by_type_month<< total_salary+purchase_sale_detail+investment+Expense.joins(:expense_type).where("extract(month from expenses.created_at)=? AND extract(year from expenses.created_at) = ?", @paid_to_month, @paid_to_year).sum(:expense)+ExpenseEntry.joins(:expense_type).where("extract(month from expense_entries.created_at)=? AND extract(year from expense_entries.created_at) = ?", @paid_to_month, @paid_to_year).sum(:amount)
      @expense_by_type[[Date::ABBR_MONTHNAMES[@paid_to_month],@paid_to_year]] =
      total_salary,
      Expense.joins(:expense_type).where("extract(month from expenses.created_at)=? AND extract(year from expenses.created_at) = ?", @paid_to_month, @paid_to_year).group(:title).sum(:expense),
      ExpenseEntry.joins(:expense_type).where("extract(month from expense_entries.created_at)=? AND extract(year from expense_entries.created_at) = ?", @paid_to_month, @paid_to_year).group(:title).sum(:amount),
      purchase_sale_detail,
      investment
      @paid_to_month = @paid_to_month - 1
      @paid_to_month == 0 ? @paid_to_year = @paid_to_year-1 : @paid_to_year
    end
    if params[:from].present?
      @paid_to_month = params[:from][:month].present? ? params[:from][:month].to_i : Date.today.month
      @paid_to_year =  params[:from][:year].present? ? params[:from][:year].to_i : Date.today.year
    else
      @paid_to_month = Date.today.month
      @paid_to_year = Date.today.year
    end
    @lastday=Time.days_in_month(@paid_to_month, @paid_to_year)
    @expense_by_day=Hash.new
    @expense_by_day_list=Array.new
    @total_salary_day=0
    @purchase_sale_detail_day=0
    @investment_day=0
    @expense_day=Array.new
    (1..@lastday).each do |i|
      total_salary=Salary.where("extract(day from created_at)=? AND extract(month from created_at)=? AND extract(year from created_at) = ?",i, @paid_to_month, @paid_to_year).sum(:paid_salary)+Salary.where("extract(day from created_at)=? AND extract(month from created_at)=? AND extract(year from created_at) = ?",i, @paid_to_month, @paid_to_year).sum(Salary.advance_paid_sql)
      purchase_sale_detail=Purchase.where("extract(day from created_at)=? AND extract(month from created_at)=? AND extract(year from created_at) = ?",i, @paid_to_month, @paid_to_year).where(kind: 'Purchase').where(sys_user_id: @suppliers).sum(:total_bill)
      investment=Investment.where("extract(day from created_at)=? AND extract(month from created_at)=? AND extract(year from created_at) = ?",i, @paid_to_month, @paid_to_year).sum(:debit)
      @expense_day=Expense.joins(:expense_type).where("extract(day from expenses.created_at)=? AND extract(month from expenses.created_at)=? AND extract(year from expenses.created_at) = ?",i, @paid_to_month, @paid_to_year).sum(:expense)+ExpenseEntry.joins(:expense_type).where("extract(day from expense_entries.created_at)=? AND extract(month from expense_entries.created_at)=? AND extract(year from expense_entries.created_at) = ?",i, @paid_to_month, @paid_to_year).sum(:amount)
      @total_salary_day=@total_salary_day+total_salary
      @purchase_sale_detail_day=@purchase_sale_detail_day+purchase_sale_detail
      @investment_day=@investment_day+investment
      @expense_by_day_list << @investment_day+@purchase_sale_detail_day+@total_salary_day+@expense_day
      @expense_by_day[i] =
      total_salary,
      Expense.joins(:expense_type).where("extract(day from expenses.created_at)=? AND extract(month from expenses.created_at)=? AND extract(year from expenses.created_at) = ?",i, @paid_to_month, @paid_to_year).group(:title).sum(:expense),
      ExpenseEntry.joins(:expense_type).where("extract(day from expense_entries.created_at)=? AND extract(month from expense_entries.created_at)=? AND extract(year from expense_entries.created_at) = ?",i, @paid_to_month, @paid_to_year).group(:title).sum(:amount),
      purchase_sale_detail,
      investment
    end

    if params[:from].present?
      @paid_to_month = params[:from][:month].present? ? params[:from][:month].to_i : Date.today.month
      @paid_to_year =  params[:from][:year].present? ? params[:from][:year].to_i : Date.today.year
    else
      @paid_to_month = Date.today.month
      @paid_to_year = Date.today.year
    end
    @revenue_by_type=Hash.new
    (1..months).each do |i|
      @paid_to_month == 0 ? @paid_to_month = 12 : @paid_to_month
      @revenue_by_type[[Date::ABBR_MONTHNAMES[@paid_to_month],@paid_to_year]] = Sale.where("extract(month from created_at)=? AND extract(year from created_at) = ?", @paid_to_month, @paid_to_year).where(kind: 'Sale').sum(:total_bill),DailySale.where("extract(month from created_at)=? AND extract(year from created_at) = ?", @paid_to_month, @paid_to_year).sum(:cash_out)
      @paid_to_month = @paid_to_month - 1
      @paid_to_month == 0 ? @paid_to_year = @paid_to_year-1 : @paid_to_year
    end

    if params[:from].present?
      @paid_to_month = params[:from][:month].present? ? params[:from][:month].to_i : Date.today.month
      @paid_to_year =  params[:from][:year].present? ? params[:from][:year].to_i : Date.today.year
    else
      @paid_to_month = Date.today.month
      @paid_to_year = Date.today.year
    end
    @lastday=Time.days_in_month(@paid_to_month, @paid_to_year)
    @revenue_by_day=Hash.new
    (1..@lastday).each do |i|
      @revenue_by_day[i] = Sale.where("extract(day from created_at)=? AND extract(month from created_at)=? AND extract(year from created_at) = ?",i, @paid_to_month, @paid_to_year).where(kind: 'Sale').sum(:total_bill),DailySale.where("extract(day from created_at)=? AND extract(month from created_at)=? AND extract(year from created_at) = ?",i, @paid_to_month, @paid_to_year).sum(:cash_out)
    end


    if params[:submit_pdf].present?
      request.format = 'pdf'
      respond_to do |format|
        format.html
        format.pdf do
          render pdf: 'index_staff_wise',
          layout: 'pdf.html',
          orientation: 'Landscape',
          page_size: 'A4',
          margin_top: '0',
          margin_right: '0',
          margin_bottom: '0',
          margin_left: '0',
          footer:  {             # optional, use 'pdf_plain' for a pdf_plain.html.pdf.erb file, defaults to main layout
            right: '[page] of [topage]'},
          encoding: "UTF-8",
          show_as_html: (params[:debug].present? || false)
        end
      end
    end

  end
 
  # The Product Report's Returns tab on its own, as a PDF: the same return
  # lines under the same date range and product filter (the page's params),
  # without the sales and costs. Made by Sidekiq like the full report's PDF.
  def product_returns_report
    unless request.format.pdf?
      return redirect_to reports_product_report_path(request.query_parameters.merge('tab' => 'returns'))
    end

    @created_at_gteq = DateTime.current.beginning_of_month
    @created_at_lteq = DateTime.now
    @products_list = ''
    if params[:q].present?
      @products_list = params[:product_id] if params[:product_id].present?
      @created_at_gteq = params[:q][:created_at_gteq].to_datetime if params[:q][:created_at_gteq].present?
      @created_at_lteq = params[:q][:created_at_lteq].to_datetime if params[:q][:created_at_lteq].present?
    end
    @return_lines = product_return_lines

    render pdf: "Product Returns",
           template: 'reports/product_returns_report',
           formats: [:pdf],
           layout: 'pdf.html',
           page_size: 'A4',
           orientation: 'Landscape',
           footer: { right: '[page] of [topage]', font_size: 8 },
           encoding: 'UTF-8',
           show_as_html: params[:debug].present?
  end

  def product_report
    @created_at_gteq = DateTime.current.beginning_of_month
    @created_at_lteq = DateTime.now
    @products = Product.all
    @products_list=''
    if params[:q].present?
      @products_list = params[:product_id] if params[:product_id].present?
      @created_at_gteq = params[:q][:created_at_gteq] if params[:q][:created_at_gteq].present?
      @created_at_lteq = params[:q][:created_at_lteq] if params[:q][:created_at_lteq].present?
      params[:q][:created_at_lteq] = params[:q][:created_at_lteq].to_date.end_of_day if params[:q][:created_at_lteq].present?
      @created_at_gteq = @created_at_gteq.to_datetime
      @created_at_lteq = @created_at_lteq.to_datetime
    end
    period = @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day

    # Rows are (title, quantity, cost, sale, discount, GST), totals the same
    # without the title. The discount is each line's share of its bill's
    # (BillDiscountShare): the form keeps the whole discount on the bill, so
    # SUM(line discount_price) was always 0 and profit ignored it. That share
    # is the whole bill discount, so @purchase_discount, which the oil station
    # page added on top, is gone.
    #
    # Lines go by their bill's Voucher date (bills_dated_in), as the sales and
    # sale returns lists file them, so the Sale total here is the sales list's
    # Total sales for the same dates.
    sale_lines, return_lines = product_report_lines(period)
    @purchase_item = product_line_sums(sale_lines, by_product: true)
    @return_items  = product_line_sums(return_lines, by_product: true)
    sums = product_report_sums(period)
    @total_all, @total_return, @salary, @advance, @expense, @investment, @purchase_raw, @carried_losses =
      sums.values_at(:total_all, :total_return, :salary, :advance, :expense, :investment, :purchase_raw,
                     :carried_losses)

    # A month's own report offers to add its loss to the next month's
    # expense (CarriedLoss, #carry_product_report_loss): the line under the
    # totals, on a report whose From and To fall in one calendar month
    # (1 Oct - 31 Oct, or part of it). The loss is the whole month's, by the
    # same rules, so @carry_month_net is that month over every product and
    # branch -- worked out only when the button may be offered.
    from_month = @created_at_gteq.to_date.beginning_of_month
    if @created_at_lteq.to_date.beginning_of_month == from_month
      @carry_month = from_month
      @carried_loss = CarriedLoss.find_by(loss_month: @carry_month)
      @carry_loss_note = product_report_carry_blocker
      @can_carry_loss = @carry_loss_note.nil?
      if @can_carry_loss
        whole_month = @carry_month.beginning_of_day..@carry_month.end_of_month.end_of_day
        month_sums = period == whole_month ? sums : product_report_sums(whole_month)
        @carry_month_net = helpers.product_report_figures(month_sums)[:t_net_profit]
      end
    end

    @purchase_raw_item = PurchaseItem.includes(:item).where(kind: 'Purchase', purchase_id: bills_dated_in(Purchase, period)).group("item_id").order('items.title asc').pluck("items.title,SUM(quantity),SUM(total_cost_price),SUM(total_sale_price),SUM(discount_price),SUM(gst_amount)")
    @purchase_raw_discount = Purchase.where(kind: 'Purchase', created_at: period).sum(:discount_price)

    @product_stock = Product.joins(:product_sub_category).group("product_sub_category_id").order("product_sub_category.title asc").pluck("product_sub_category.title,sum(stock)")

    # The Returns tab: every sale return line in the period, one row each,
    # under the same date range and product filter as @total_return so its
    # footer adds up to the same figures.
    @return_lines = product_return_lines
    @q = City.ransack(params[:q])
    @cities = @q.result

    # The page's Download PDF (reports/product_report.pdf, same filters).
    # `render pdf:` goes through BackgroundPdf: the HTML is rendered here and
    # PdfExportJob makes the PDF in Sidekiq; the browser gets the preparing
    # page, which opens the file when it is ready.
    if request.format.pdf? && params[:submit_pdf_staff_with].blank?
      return render pdf: "Product Report",
                    template: 'reports/product_report',
                    formats: [:pdf],
                    layout: 'pdf.html',
                    page_size: 'A4',
                    orientation: 'Landscape',
                    footer: { right: '[page] of [topage]', font_size: 8 },
                    encoding: 'UTF-8',
                    show_as_html: params[:debug].present?
    end

    if params[:submit_pdf_staff_with].present?
      if @q.result.count > 0
        @q.sorts = 'created_at desc' if @q.sorts.empty?
      end
      @reports_pdf=@q.result
      request.format = 'pdf'
      respond_to do |format|
        format.html
        format.pdf do
          render pdf: 'index_staff_wise',
          layout: 'pdf.html',
          page_size: 'A4',
          margin_top: '0',
          margin_right: '0',
          margin_bottom: '0',
          margin_left: '0',
          footer:  {             # optional, use 'pdf_plain' for a pdf_plain.html.pdf.erb file, defaults to main layout
            right: '[page] of [topage]'},
          encoding: "UTF-8",
          show_as_html: (params[:debug].present? || false)
        end
      end
    end
  end

  def sale_report
    if params[:daily_sales].present?
      @paid_to_day = Date.today.day
      @paid_to_month = params[:daily_sales][:month]
      @paid_to_year = params[:daily_sales][:year]
      @lastday=Time.days_in_month(@paid_to_month.to_i, @paid_to_year.to_i)
    else
      @paid_to_day = Date.today.day
      @paid_to_month = Date.today.month
      @paid_to_year = Date.today.year
      @lastday=Time.days_in_month(@paid_to_month, @paid_to_year)
    end

    @created_at_gteq = DateTime.now-30
    @created_at_lteq = DateTime.now
    if params[:q].present?
      @created_at_gteq = params[:q][:created_at_gteq] if params[:q][:created_at_gteq].present?
      @created_at_lteq = params[:q][:created_at_lteq] if params[:q][:created_at_lteq].present?
      @created_at_gteq = @created_at_gteq.to_datetime
      @created_at_lteq = @created_at_lteq.to_datetime
    end
    @q = City.ransack(params[:q])
    @cities = @q.result
    @reports = @q.result.page(params[:page]).per(100)

    @sale = Sale.where(kind: 'Sale',created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day ).group("DATE(created_at)").sum(:total_bill)
    @sale_discount = Sale.where(kind: 'Sale',created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day ).group("DATE(created_at)").sum(:discount_price)
    @purchase = Purchase.where(kind: 'Purchase',created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day).group("DATE(created_at)").sum(:total_bill)
    @purchase_discount = Purchase.where(kind: 'Purchase',created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day).group("DATE(created_at)").sum(:discount_price)
    @salary = Salary.where(created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day).group("DATE(created_at)").sum(:paid_salary)
    @advance = Salary.where(created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day).group("DATE(created_at)").sum(Salary.advance_paid_sql)
    @expense = ExpenseEntry.where(created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day).group("DATE(created_at)").sum(:amount)
    @investment = Investment.where(created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day).group("DATE(created_at)").sum(:debit)

    @sale_total = Sale.where(kind: 'Sale',created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day ).sum(:total_bill)
    @sale_discount_total = Sale.where(kind: 'Sale',created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day ).sum(:discount_price)
    @purchase_total = Purchase.where(kind: 'Purchase',created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day).sum(:total_bill)
    @purchase_discount_total = Purchase.where(kind: 'Purchase',created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day).sum(:discount_price)
    @salary_total   = Salary.where(created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day).sum(:paid_salary)
    @advance_total = Salary.where(created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day).sum(Salary.advance_paid_sql)
    @expense_total  = ExpenseEntry.where(created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day).sum(:amount)
    @investment_total  = Investment.where(created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day).sum(:debit)
    if params[:submit_pdf].present?
      if @q.result.count > 0
        @q.sorts = 'created_at desc' if @q.sorts.empty?
      end
      @reports_pdf=@q.result
      request.format = 'pdf'
      respond_to do |format|
        format.html
        format.pdf do
          render pdf: 'index_staff_wise',
          layout: 'pdf.html',
          page_size: 'A4',
          margin_top: '0',
          margin_right: '0',
          margin_bottom: '0',
          margin_left: '0',
          footer:  {             # optional, use 'pdf_plain' for a pdf_plain.html.pdf.erb file, defaults to main layout
            right: '[page] of [topage]'},
          encoding: "UTF-8",
          show_as_html: true
        end
      end
    end

  end

  def custom_date_report
    date = params[:date].gsub('-', '')
    file_path = Dir[Rails.root.join("../../shared/reports/daily/#{date}/#{current_user&.superAdmin&.company_type}/chart-of-account-report.pdf").to_s]
    if file_path.present?
      send_file(file_path[0], filename: "chart-of-account-report-of-#{params[:date]}.pdf", type: 'application/pdf', disposition: 'attachment')
    else
      flash[:alert] = 'File not found.'
      redirect_to reports_chart_of_account_path
    end
  end


  def sale_report_analytics
    type = params[:type]
    case type
    when 'daily'
      date_limit = DateTime.current.all_day
    when 'weekly'
      date_limit = DateTime.current.all_week
    when 'monthly'
      date_limit = DateTime.current.all_month
    when 'yearly'
      date_limit = DateTime.current.all_year
    else
      date_limit = DateTime.current.all_day
    end

    @sale_total = Sale.where(kind: 'Sale',created_at: date_limit ).sum(:total_bill)
    @sale_discount_total = Sale.where(kind: 'Sale',created_at: date_limit ).sum(:discount_price)
    @purchase_total = Purchase.where(kind: 'Purchase',created_at: date_limit).sum(:total_bill)
    @purchase_discount_total = Purchase.where(kind: 'Purchase',created_at: date_limit).sum(:discount_price)
    @investment_total  = Investment.where(created_at: date_limit).sum(:debit)

    @salary_total   = Salary.where(created_at: date_limit).sum(:paid_salary)
    @advance_total = Salary.where(created_at: date_limit).sum(Salary.advance_paid_sql)
    @expense_total  = ExpenseEntry.where(created_at: date_limit).sum(:amount)
    @total_profit = (@sale_total.to_f-@sale_discount_total.to_f)-
                   ((@purchase_total.to_f- @purchase_discount_total.to_f)+(@investment_total.to_f)+
                     (@salary_total.to_f+@advance_total.to_f)+(@expense_total.to_f))

    @values_arr = [@investment_total.to_f, @purchase_total.to_f- @purchase_discount_total.to_f,
                   @expense_total.to_f, @sale_total.to_f-@sale_discount_total.to_f, @total_profit
                   ]
    @keys_arr = ['Investments', 'Purchase', 'Expense', 'Sale', 'Total-Profit']
    respond_to do |format|
      format.js
    end
  end

  def sale_report_0
    if params[:daily_sales].present?
      @paid_to_day = Date.today.day
      @paid_to_month = params[:daily_sales][:month]
      @paid_to_year = params[:daily_sales][:year]
      @lastday=Time.days_in_month(@paid_to_month.to_i, @paid_to_year.to_i)
    else
      @paid_to_day = Date.today.day
      @paid_to_month = Date.today.month
      @paid_to_year = Date.today.year
      @lastday=Time.days_in_month(@paid_to_month, @paid_to_year)
    end

    @total_quantity=0
    @total_cost_price=0
    @total_sale_price=0
    @total_discount=0
    @total_total=0
    @total_profit_without_envesment=0
    @total_profit=0
    @total_expense=0
    @sale_report=Hash.new
    (1..@lastday).each do |i|

      @q = SaleItem.where("extract(day from created_at)=? AND extract(month from created_at)=? AND extract(year from created_at)=?",i,@paid_to_month,@paid_to_year).where(kind: 'Sale').ransack()
      @expense = Expense.where("extract(day from expenses.created_at)=? AND extract(month from expenses.created_at)=? AND extract(year from expenses.created_at) = ?",i, @paid_to_month, @paid_to_year).sum(:expense)
      items=@q.result
      items.each do |item|
        if item.product_id.present?
          quantity=item.quantity.present? ? item.quantity : 0
          product_cost=Product.find(item.product_id).cost.present? ?  Product.find(item.product_id).cost : 0
          cost_price=product_cost*quantity
          sale_price=item.total_sale_price.present? ? item.total_sale_price : 0
          discount=item.discount_price.present? ? item.discount_price : 0
          total=sale_price-discount
          profit=total-cost_price
          size_1=item.size_1.to_i
          size_2=item.size_2.to_i
          size_3=item.size_3.to_i
          size_4=item.size_4.to_i
          size_5=item.size_5.to_i
          size_6=item.size_6.to_i
          size_7=item.size_7.to_i
          size_8=item.size_8.to_i
          size_9=item.size_9.to_i
          size_10=item.size_10.to_i
          size_11=item.size_11.to_i
          size_12=item.size_12.to_i
          size_13=item.size_13.to_i
          @quantity+=quantity
          @cost_price+=cost_price
          @sale_price+=sale_price
          @discount+=discount
          @total+=total
          @profit+=profit
          @size_1+=size_1
          @size_2+=size_2
          @size_3+=size_3
          @size_4+=size_4
          @size_5+=size_5
          @size_6+=size_6
          @size_7+=size_7
          @size_8+=size_8
          @size_9+=size_9
          @size_10+=size_10
          @size_11+=size_11
          @size_12+=size_12
          @size_13+=size_13
        end
      end
      @total = @total-@expense
      @profit = @total-@cost_price
      @sale_report[i] = @quantity.round(2),@cost_price.round(2),@sale_price.round(2),@discount.round(2),@total.round(2),@profit.round(2),@expense,@size_1,@size_2,@size_3,@size_4,@size_5,@size_6,@size_7,@size_8,@size_9,@size_10,@size_11,@size_12,@size_13
      @total_quantity+=@quantity
      @total_cost_price+=@cost_price
      @total_sale_price+=@sale_price
      @total_discount+=@discount
      @total_total+=@total
      @total_profit_without_envesment+=@profit
      @total_profit+=@profit
      @total_expense+=@expense

    end
  end

  def previous_raw_product_purchase
    #previous_raw_product_purchase
    @prpp_quantity = PurchaseItem.includes(:item).where("purchase_items.created_at<=?",@start_date).where(kind: 'Purchase',product_id:nil).group('items.title').order('items.title asc').sum(:quantity)
    @prpp_total_cost_price = PurchaseItem.includes(:item).where("purchase_items.created_at<=?",@start_date).where(kind: 'Purchase',product_id:nil).group('items.title').order('items.title asc').sum(:total_cost_price)
    @prpp_total_sale_price = PurchaseItem.includes(:item).where("purchase_items.created_at<=?",@start_date).where(kind: 'Purchase',product_id:nil).group('items.title').order('items.title asc').sum(:total_sale_price)
    @prpp_discount_price = PurchaseItem.includes(:item).where("purchase_items.created_at<=?",@start_date).where(kind: 'Purchase',product_id:nil).group('items.title').order('items.title asc').sum(:discount_price)
    @prpp_gst_amount = PurchaseItem.includes(:item).where("purchase_items.created_at<=?",@start_date).where(kind: 'Purchase',product_id:nil).group('items.title').order('items.title asc').sum(:gst_amount)

    @prpp_quantity_total = PurchaseItem.includes(:item).where("purchase_items.created_at<=?",@start_date).where(kind: 'Purchase',product_id:nil).sum(:quantity)
    @prpp_total_cost_price_total = PurchaseItem.includes(:item).where("purchase_items.created_at<=?",@start_date).where(kind: 'Purchase',product_id:nil).sum(:total_cost_price)
    @prpp_total_sale_price_total = PurchaseItem.includes(:item).where("purchase_items.created_at<=?",@start_date).where(kind: 'Purchase',product_id:nil).sum(:total_sale_price)
    @prpp_discount_price_total = PurchaseItem.includes(:item).where("purchase_items.created_at<=?",@start_date).where(kind: 'Purchase',product_id:nil).sum(:discount_price)
    @prpp_gst_amount_total = PurchaseItem.includes(:item).where("purchase_items.created_at<=?",@start_date).where(kind: 'Purchase',product_id:nil).sum(:gst_amount)
    @prpp_expense_total =  VoucherQuery.sum(VoucherQuery.headers.map { |vouchers| vouchers.includes(:expense_entries).where("#{vouchers.table_name}.created_at<=?",@start_date) }, 'expense_entries.amount')            
  end
  
  def current_raw_product_purchase
    @crpp_quantity = PurchaseItem.includes(:item).where("purchase_items.created_at>=? AND purchase_items.created_at<=?",@start_date,@end_date).where(kind: 'Purchase',product_id:nil).group('items.title').order('items.title asc').sum(:quantity)
    @crpp_total_cost_price = PurchaseItem.includes(:item).where("purchase_items.created_at>=? AND purchase_items.created_at<=?",@start_date,@end_date).where(kind: 'Purchase',product_id:nil).group('items.title').order('items.title asc').sum(:total_cost_price)
    @crpp_total_sale_price = PurchaseItem.includes(:item).where("purchase_items.created_at>=? AND purchase_items.created_at<=?",@start_date,@end_date).where(kind: 'Purchase',product_id:nil).group('items.title').order('items.title asc').sum(:total_sale_price)
    @crpp_discount_price = PurchaseItem.includes(:item).where("purchase_items.created_at>=? AND purchase_items.created_at<=?",@start_date,@end_date).where(kind: 'Purchase',product_id:nil).group('items.title').order('items.title asc').sum(:discount_price)
    @crpp_gst_amount = PurchaseItem.includes(:item).where("purchase_items.created_at>=? AND purchase_items.created_at<=?",@start_date,@end_date).where(kind: 'Purchase',product_id:nil).group('items.title').order('items.title asc').sum(:gst_amount)

    @crpp_quantity_total = PurchaseItem.includes(:item).where("purchase_items.created_at>=? AND purchase_items.created_at<=?",@start_date,@end_date).where(kind: 'Purchase',product_id:nil).sum(:quantity)
    @crpp_total_cost_price_total = PurchaseItem.includes(:item).where("purchase_items.created_at>=? AND purchase_items.created_at<=?",@start_date,@end_date).where(kind: 'Purchase',product_id:nil).sum(:total_cost_price)
    @crpp_total_sale_price_total = PurchaseItem.includes(:item).where("purchase_items.created_at>=? AND purchase_items.created_at<=?",@start_date,@end_date).where(kind: 'Purchase',product_id:nil).sum(:total_sale_price)
    @crpp_discount_price_total = PurchaseItem.includes(:item).where("purchase_items.created_at>=? AND purchase_items.created_at<=?",@start_date,@end_date).where(kind: 'Purchase',product_id:nil).sum(:discount_price)
    @crpp_gst_amount_total = PurchaseItem.includes(:item).where("purchase_items.created_at>=? AND purchase_items.created_at<=?",@start_date,@end_date).where(kind: 'Purchase',product_id:nil).sum(:gst_amount)
    @crpp_expense_total =  VoucherQuery.sum(VoucherQuery.headers.map { |vouchers| vouchers.includes(:expense_entries).where("#{vouchers.table_name}.created_at>=? AND #{vouchers.table_name}.created_at<=?",@start_date,@end_date) }, 'expense_entries.amount')    
  end

  def previous_raw_product_sale
    @prps_quantity = SaleItem.includes(product: :item_type).where("sale_items.created_at<=? ",@start_date).where(kind: 'Sale',item_id:nil).where('products.item_type_id':[1,2]).group('item_types.title').order('item_types.title asc').sum(:quantity)
    @prps_total_cost_price = SaleItem.includes(product: :item_type).where("sale_items.created_at<=? ",@start_date).where(kind: 'Sale',item_id:nil).where('products.item_type_id':[1,2]).group('item_types.title').order('item_types.title asc').sum(:total_cost_price)
    @prps_total_sale_price = SaleItem.includes(product: :item_type).where("sale_items.created_at<=? ",@start_date).where(kind: 'Sale',item_id:nil).where('products.item_type_id':[1,2]).group('item_types.title').order('item_types.title asc').sum(:total_sale_price)
    @prps_discount_price = SaleItem.includes(product: :item_type).where("sale_items.created_at<=? ",@start_date).where(kind: 'Sale',item_id:nil).where('products.item_type_id':[1,2]).group('item_types.title').order('item_types.title asc').sum(:discount_price)
    @prps_gst_amount = SaleItem.includes(product: :item_type).where("sale_items.created_at<=? ",@start_date).where(kind: 'Sale',item_id:nil).where('products.item_type_id':[1,2]).group('item_types.title').order('item_types.title asc').sum(:gst_amount)

    @prps_quantity_total = SaleItem.includes(product: :item_type).where("sale_items.created_at<=? ",@start_date).where(kind: 'Sale',item_id:nil).where('products.item_type_id':[1,2]).sum(:quantity)
    @prps_total_cost_price_total = SaleItem.includes(product: :item_type).where("sale_items.created_at<=? ",@start_date).where(kind: 'Sale',item_id:nil).where('products.item_type_id':[1,2]).sum(:total_cost_price)
    @prps_total_sale_price_total = SaleItem.includes(product: :item_type).where("sale_items.created_at<=? ",@start_date).where(kind: 'Sale',item_id:nil).where('products.item_type_id':[1,2]).sum(:total_sale_price)
    @prps_discount_price_total = SaleItem.includes(product: :item_type).where("sale_items.created_at<=? ",@start_date).where(kind: 'Sale',item_id:nil).where('products.item_type_id':[1,2]).sum(:discount_price)
    @prps_gst_amount_total = SaleItem.includes(product: :item_type).where("sale_items.created_at<=? ",@start_date).where(kind: 'Sale',item_id:nil).where('products.item_type_id':[1,2]).sum(:gst_amount)
  end

  def current_raw_product_sale    
    @crps_quantity = SaleItem.includes(product: :item_type).where("sale_items.created_at>=? AND sale_items.created_at<=?",@start_date,@end_date).where(kind: 'Sale',item_id:nil).where('products.item_type_id':[1,2]).group('item_types.title').order('item_types.title asc').sum(:quantity)
    @crps_total_cost_price = SaleItem.includes(product: :item_type).where("sale_items.created_at>=? AND sale_items.created_at<=?",@start_date,@end_date).where(kind: 'Sale',item_id:nil).where('products.item_type_id':[1,2]).group('item_types.title').order('item_types.title asc').sum(:total_cost_price)
    @crps_total_sale_price = SaleItem.includes(product: :item_type).where("sale_items.created_at>=? AND sale_items.created_at<=?",@start_date,@end_date).where(kind: 'Sale',item_id:nil).where('products.item_type_id':[1,2]).group('item_types.title').order('item_types.title asc').sum(:total_sale_price)
    @crps_discount_price = SaleItem.includes(product: :item_type).where("sale_items.created_at>=? AND sale_items.created_at<=?",@start_date,@end_date).where(kind: 'Sale',item_id:nil).where('products.item_type_id':[1,2]).group('item_types.title').order('item_types.title asc').sum(:discount_price)

    @crps_gst_amount_total = SaleItem.includes(product: :item_type).where("sale_items.created_at>=? AND sale_items.created_at<=?",@start_date,@end_date).where(kind: 'Sale',item_id:nil).where('products.item_type_id':[1,2]).sum(:gst_amount)
    @crps_quantity_total = SaleItem.includes(product: :item_type).where("sale_items.created_at>=? AND sale_items.created_at<=?",@start_date,@end_date).where(kind: 'Sale',item_id:nil).where('products.item_type_id':[1,2]).sum(:quantity)
    @crps_total_cost_price_total = SaleItem.includes(product: :item_type).where("sale_items.created_at>=? AND sale_items.created_at<=?",@start_date,@end_date).where(kind: 'Sale',item_id:nil).where('products.item_type_id':[1,2]).sum(:total_cost_price)
    @crps_total_sale_price_total = SaleItem.includes(product: :item_type).where("sale_items.created_at>=? AND sale_items.created_at<=?",@start_date,@end_date).where(kind: 'Sale',item_id:nil).where('products.item_type_id':[1,2]).sum(:total_sale_price)
    @crps_discount_price_total = SaleItem.includes(product: :item_type).where("sale_items.created_at>=? AND sale_items.created_at<=?",@start_date,@end_date).where(kind: 'Sale',item_id:nil).where('products.item_type_id':[1,2]).sum(:discount_price)
    @crps_gst_amount_total = SaleItem.includes(product: :item_type).where("sale_items.created_at>=? AND sale_items.created_at<=?",@start_date,@end_date).where(kind: 'Sale',item_id:nil).where('products.item_type_id':[1,2]).sum(:gst_amount)
  end

  def previous_product_purchase
    @ppp_quantity = PurchaseItem.includes(:product).where("purchase_items.created_at<=?",@start_date).where(kind: 'Purchase',item_id:nil).where.not('products.item_type_id':[1,2]).group('products.title').order('products.title asc').sum(:quantity)
    @ppp_total_cost_price = PurchaseItem.includes(:product).where("purchase_items.created_at<=?",@start_date).where(kind: 'Purchase',item_id:nil).where.not('products.item_type_id':[1,2]).group('products.title').order('products.title asc').sum(:total_cost_price)
    @ppp_total_sale_price = PurchaseItem.includes(:product).where("purchase_items.created_at<=?",@start_date).where(kind: 'Purchase',item_id:nil).where.not('products.item_type_id':[1,2]).group('products.title').order('products.title asc').sum(:total_sale_price)
    @ppp_discount_price = PurchaseItem.includes(:product).where("purchase_items.created_at<=?",@start_date).where(kind: 'Purchase',item_id:nil).where.not('products.item_type_id':[1,2]).group('products.title').order('products.title asc').sum(:discount_price)
    @ppp_gst_amount = PurchaseItem.includes(:product).where("purchase_items.created_at<=?",@start_date).where(kind: 'Purchase',item_id:nil).where.not('products.item_type_id':[1,2]).group('products.title').order('products.title asc').sum(:gst_amount)

    @ppp_quantity_total = PurchaseItem.includes(:product).where("purchase_items.created_at<=?",@start_date).where(kind: 'Purchase',item_id:nil).where.not('products.item_type_id':[1,2]).sum(:quantity)
    @ppp_total_cost_price_total = PurchaseItem.includes(:product).where("purchase_items.created_at<=?",@start_date).where(kind: 'Purchase',item_id:nil).where.not('products.item_type_id':[1,2]).sum(:total_cost_price)
    @ppp_total_sale_price_total = PurchaseItem.includes(:product).where("purchase_items.created_at<=?",@start_date).where(kind: 'Purchase',item_id:nil).where.not('products.item_type_id':[1,2]).sum(:total_sale_price)
    @ppp_discount_price_total = PurchaseItem.includes(:product).where("purchase_items.created_at<=?",@start_date).where(kind: 'Purchase',item_id:nil).where.not('products.item_type_id':[1,2]).sum(:discount_price)
    @ppp_gst_amount_total = PurchaseItem.includes(:product).where("purchase_items.created_at<=?",@start_date).where(kind: 'Purchase',item_id:nil).where.not('products.item_type_id':[1,2]).sum(:gst_amount)
  end

  def current_product_purchase
    @cpp_quantity = PurchaseItem.includes(:product).where("purchase_items.created_at>=? AND purchase_items.created_at<=?",@start_date,@end_date).where(kind: 'Purchase',item_id:nil).where.not('products.item_type_id':[1,2]).group('products.title').order('products.title asc').sum(:quantity)
    @cpp_total_cost_price = PurchaseItem.includes(:product).where("purchase_items.created_at>=? AND purchase_items.created_at<=?",@start_date,@end_date).where(kind: 'Purchase',item_id:nil).where.not('products.item_type_id':[1,2]).group('products.title').order('products.title asc').sum(:total_cost_price)
    @cpp_total_sale_price = PurchaseItem.includes(:product).where("purchase_items.created_at>=? AND purchase_items.created_at<=?",@start_date,@end_date).where(kind: 'Purchase',item_id:nil).where.not('products.item_type_id':[1,2]).group('products.title').order('products.title asc').sum(:total_sale_price)
    @cpp_discount_price = PurchaseItem.includes(:product).where("purchase_items.created_at>=? AND purchase_items.created_at<=?",@start_date,@end_date).where(kind: 'Purchase',item_id:nil).where.not('products.item_type_id':[1,2]).group('products.title').order('products.title asc').sum(:discount_price)
    @cpp_gst_amount = PurchaseItem.includes(:product).where("purchase_items.created_at>=? AND purchase_items.created_at<=?",@start_date,@end_date).where(kind: 'Purchase',item_id:nil).where.not('products.item_type_id':[1,2]).group('products.title').order('products.title asc').sum(:gst_amount)

    @cpp_quantity_total = PurchaseItem.includes(:product).where("purchase_items.created_at>=? AND purchase_items.created_at<=?",@start_date,@end_date).where(kind: 'Purchase',item_id:nil).where.not('products.item_type_id':[1,2]).sum(:quantity)
    @cpp_total_cost_price_total = PurchaseItem.includes(:product).where("purchase_items.created_at>=? AND purchase_items.created_at<=?",@start_date,@end_date).where(kind: 'Purchase',item_id:nil).where.not('products.item_type_id':[1,2]).sum(:total_cost_price)
    @cpp_total_sale_price_total = PurchaseItem.includes(:product).where("purchase_items.created_at>=? AND purchase_items.created_at<=?",@start_date,@end_date).where(kind: 'Purchase',item_id:nil).where.not('products.item_type_id':[1,2]).sum(:total_sale_price)
    @cpp_discount_price_total = PurchaseItem.includes(:product).where("purchase_items.created_at>=? AND purchase_items.created_at<=?",@start_date,@end_date).where(kind: 'Purchase',item_id:nil).where.not('products.item_type_id':[1,2]).sum(:discount_price)
    @cpp_gst_amount_total = PurchaseItem.includes(:product).where("purchase_items.created_at>=? AND purchase_items.created_at<=?",@start_date,@end_date).where(kind: 'Purchase',item_id:nil).where.not('products.item_type_id':[1,2]).sum(:gst_amount)
  end

  def previous_product_sale
    @pps_quantity = SaleItem.includes(:product).where("sale_items.created_at<=? ",@start_date).where(kind: 'Sale',item_id:nil).where.not('products.item_type_id':[1,2]).group('products.title').order('products.title asc').sum(:quantity)
    @pps_total_cost_price = SaleItem.includes(:product).where("sale_items.created_at<=? ",@start_date).where(kind: 'Sale',item_id:nil).where.not('products.item_type_id':[1,2]).group('products.title').order('products.title asc').sum(:total_cost_price)
    @pps_total_sale_price = SaleItem.includes(:product).where("sale_items.created_at<=? ",@start_date).where(kind: 'Sale',item_id:nil).where.not('products.item_type_id':[1,2]).group('products.title').order('products.title asc').sum(:total_sale_price)
    @pps_discount_price = SaleItem.includes(:product).where("sale_items.created_at<=? ",@start_date).where(kind: 'Sale',item_id:nil).where.not('products.item_type_id':[1,2]).group('products.title').order('products.title asc').sum(:discount_price)
    @pps_gst_amount = SaleItem.includes(:product).where("sale_items.created_at<=? ",@start_date).where(kind: 'Sale',item_id:nil).where.not('products.item_type_id':[1,2]).group('products.title').order('products.title asc').sum(:gst_amount)

    @pps_quantity_total = SaleItem.includes(product: :item_type).where("sale_items.created_at<=? ",@start_date).where(kind: 'Sale',item_id:nil).where.not('products.item_type_id':[1,2]).sum(:quantity)
    @pps_total_cost_price_total = SaleItem.includes(product: :item_type).where("sale_items.created_at<=? ",@start_date).where(kind: 'Sale',item_id:nil).where.not('products.item_type_id':[1,2]).sum(:total_cost_price)
    @pps_total_sale_price_total = SaleItem.includes(product: :item_type).where("sale_items.created_at<=? ",@start_date).where(kind: 'Sale',item_id:nil).where.not('products.item_type_id':[1,2]).sum(:total_sale_price)
    @pps_discount_price_total = SaleItem.includes(product: :item_type).where("sale_items.created_at<=? ",@start_date).where(kind: 'Sale',item_id:nil).where.not('products.item_type_id':[1,2]).sum(:discount_price)
    @pps_gst_amount_total = SaleItem.includes(product: :item_type).where("sale_items.created_at<=? ",@start_date).where(kind: 'Sale',item_id:nil).where.not('products.item_type_id':[1,2]).sum(:gst_amount)
  end

  def current_product_sale
    @cps_quantity = SaleItem.includes(:product).where("sale_items.created_at>=? AND sale_items.created_at<=?",@start_date,@end_date).where(kind: 'Sale',item_id:nil).where.not('products.item_type_id':[1,2]).group('products.title').order('products.title asc').sum(:quantity)
    @cps_total_cost_price = SaleItem.includes(:product).where("sale_items.created_at>=? AND sale_items.created_at<=?",@start_date,@end_date).where(kind: 'Sale',item_id:nil).where.not('products.item_type_id':[1,2]).group('products.title').order('products.title asc').sum(:total_cost_price)
    @cps_total_sale_price = SaleItem.includes(:product).where("sale_items.created_at>=? AND sale_items.created_at<=?",@start_date,@end_date).where(kind: 'Sale',item_id:nil).where.not('products.item_type_id':[1,2]).group('products.title').order('products.title asc').sum(:total_sale_price)
    @cps_discount_price = SaleItem.includes(:product).where("sale_items.created_at>=? AND sale_items.created_at<=?",@start_date,@end_date).where(kind: 'Sale',item_id:nil).where.not('products.item_type_id':[1,2]).group('products.title').order('products.title asc').sum(:discount_price)
    @cps_gst_amount = SaleItem.includes(:product).where("sale_items.created_at>=? AND sale_items.created_at<=?",@start_date,@end_date).where(kind: 'Sale',item_id:nil).where.not('products.item_type_id':[1,2]).group('products.title').order('products.title asc').sum(:gst_amount)

    @cps_quantity_total = SaleItem.includes(:product).where("sale_items.created_at>=? AND sale_items.created_at<=?",@start_date,@end_date).where(kind: 'Sale',item_id:nil).where.not('products.item_type_id':[1,2]).sum(:quantity)
    @cps_total_cost_price_total = SaleItem.includes(:product).where("sale_items.created_at>=? AND sale_items.created_at<=?",@start_date,@end_date).where(kind: 'Sale',item_id:nil).where.not('products.item_type_id':[1,2]).sum(:total_cost_price)
    @cps_total_sale_price_total = SaleItem.includes(:product).where("sale_items.created_at>=? AND sale_items.created_at<=?",@start_date,@end_date).where(kind: 'Sale',item_id:nil).where.not('products.item_type_id':[1,2]).sum(:total_sale_price)
    @cps_discount_price_total = SaleItem.includes(:product).where("sale_items.created_at>=? AND sale_items.created_at<=?",@start_date,@end_date).where(kind: 'Sale',item_id:nil).where.not('products.item_type_id':[1,2]).sum(:discount_price)
    @cps_gst_amount_total = SaleItem.includes(:product).where("sale_items.created_at>=? AND sale_items.created_at<=?",@start_date,@end_date).where(kind: 'Sale',item_id:nil).where.not('products.item_type_id':[1,2]).sum(:gst_amount) 
  end
  
  def v2_stock_report
    @items = Item.all
    @products = Product.where.not(item_type_id:[1,2])
    @start_date = params.dig(:q, :created_at_gteq)&.to_datetime || DateTime.now.beginning_of_month
    @end_date = params.dig(:q, :created_at_lteq)&.to_datetime&.end_of_day || DateTime.now.end_of_day
    @days = (@end_date - @start_date).floor

    #previous_raw_product_purchase
    previous_raw_product_purchase
    #current_raw_product_purchase
    current_raw_product_purchase


    if @pos_setting.sys_type=='OilStation'

      #previous_raw_product_sale
      previous_raw_product_sale
      #current_raw_product_sale
      current_raw_product_sale

      #previous_raw_product_sale
      previous_product_purchase
      #current_raw_product_sale
      current_product_purchase

      #previous_product_sale
      previous_product_sale
      #current_product_sale
      current_product_sale
    else
      #previous_raw_product_sale

      #current_raw_product_sale
    end
  
    @q=Product.ransack()
    @q.result    
  end

  def stock_report
    if params[:daily_sales].present?
      @paid_to_day = Date.today.day
      # to_i, not the raw param. These arrive from the form as Strings and
      # every later use is arithmetic or an Array index:
      # `@paid_to_month - 1` and `Date::ABBR_MONTHNAMES[@paid_to_month]`
      # both raise TypeError ("no implicit conversion of String into
      # Integer"), so submitting the month/year picker — this page's only
      # control — always 500'd. Only @lastday below was converting.
      @paid_to_month = params[:daily_sales][:month].to_i
      @paid_to_year = params[:daily_sales][:year].to_i
      @lastday=Time.days_in_month(@paid_to_month.to_i, @paid_to_year.to_i)
    else
      @paid_to_day = Date.today.day
      @paid_to_month = Date.today.month
      @paid_to_year = Date.today.year
      @lastday=Time.days_in_month(@paid_to_month, @paid_to_year)
    end

    @stock_report_day=Hash.new
    @total_stock_day=0
    @sale_stock_day=0
    @final_stock_day=0
    @remaning_stock_day=0
    @purchase_stock_day=0
    @q=Product.ransack()
    @q.result
    (1..@lastday).each do |i|
      sale=SaleItem.where("extract(day from created_at)=? AND extract(month from created_at)=? AND extract(year from created_at)=?",i,@paid_to_month,@paid_to_year).where(kind: 'Sale').sum(:total_sale_price)
      purchase=PurchaseItem.where("extract(day from created_at)=? AND extract(month from created_at)=? AND extract(year from created_at)=?",i,@paid_to_month,@paid_to_year).where(kind: 'Purchase').sum(:total_cost_price)
      stock=purchase-sale
      @total_stock_day+=stock
      @sale_stock_day+=sale
      @purchase_stock_day+=purchase
      @remaning_stock_day+=stock
      @final_stock_day+=@total_stock_day
      @stock_report_day[i] = purchase,sale,stock,@total_stock_day
    end
    @sale_stock=0
    @total_stock=0
    @final_stock=0
    @remaning_stock=0
    @purchase_stock=0
    @stock_report=Hash.new
    (1..12).each do |i|
      @paid_to_month == 0 ? @paid_to_month = 12 : @paid_to_month
      sale=SaleItem.where("extract(month from created_at)=? AND extract(year from created_at)=?",@paid_to_month,@paid_to_year).where(kind: 'Sale').sum(:total_sale_price)
      purchase=PurchaseItem.where("extract(month from created_at)=? AND extract(year from created_at)=?",@paid_to_month,@paid_to_year).where(kind: 'Purchase').sum(:total_cost_price)
      stock=purchase-sale
      @total_stock+=stock
      @sale_stock+=sale
      @purchase_stock+=purchase
      @remaning_stock+=stock
      @final_stock+=@total_stock
      @stock_report[[Date::ABBR_MONTHNAMES[@paid_to_month],@paid_to_year]] = purchase,sale,stock,@total_stock
      @paid_to_month = @paid_to_month - 1
      @paid_to_month == 0 ? @paid_to_year = @paid_to_year-1 : @paid_to_year
    end

  end


  def purchase_audit_report
    @purchase_bill = Purchase.where(kind: 'Purchase').group("DATE(created_at)").sum(:total_bill)
    @purchase_amount = Purchase.where(kind: 'Purchase').group("DATE(created_at)").sum(:amount)
    @purchase_discount = Purchase.where(kind: 'Purchase').group("DATE(created_at)").sum(:discount_price)

    @purchase_bill_total = Purchase.where(kind: 'Purchase').sum(:total_bill)
    @purchase_amount_total = Purchase.where(kind: 'Purchase').sum(:amount)
    @purchase_discount_total = Purchase.where(kind: 'Purchase').sum(:discount_price)

    @purchase_ledger_book_debit = Purchase.joins(:ledger_book).where(kind: 'Purchase').group("DATE(purchases.created_at)").sum(:debit)
    @purchase_ledger_book_credit = Purchase.joins(:ledger_book).where(kind: 'Purchase').group("DATE(purchases.created_at)").sum(:credit)

    @purchase_ledger_book_debit_total = Purchase.joins(:ledger_book).where(kind: 'Purchase').sum(:debit)
    @purchase_ledger_book_credit_total = Purchase.joins(:ledger_book).where(kind: 'Purchase').sum(:credit)

    @account_debit = Purchase.joins(:payments).where(kind: 'Purchase').group("DATE(purchases.created_at)").sum(:debit)
    @account_credit = Purchase.joins(:payments).where(kind: 'Purchase').group("DATE(purchases.created_at)").sum(:credit)

    @account_debit_total = Purchase.joins(:payments).where(kind: 'Purchase').sum(:debit)
    @account_credit_total = Purchase.joins(:payments).where(kind: 'Purchase').sum(:credit)
  end
  def sale_audit_report

    @sale_product = SaleItem.joins(:product).where(kind: 'Sale').group("DATE(sale_items.created_at)").sum(:total_sale_price)
    @sale_item = SaleItem.joins(:item).where(kind: 'Sale').group("DATE(sale_items.created_at)").sum(:total_sale_price)
    @sale_product_total = SaleItem.joins(:product).where(kind: 'Sale').sum(:total_sale_price)
    @sale_item_total = SaleItem.joins(:item).where(kind: 'Sale').sum(:total_sale_price)

    @sale_bill = Sale.where(kind: 'Sale').group("DATE(created_at)").sum(:total_bill)
    @sale_amount = Sale.where(kind: 'Sale').group("DATE(created_at)").sum(:amount)
    @sale_discount = Sale.where(kind: 'Sale').group("DATE(created_at)").sum(:discount_price)

    @sale_bill_total = Sale.where(kind: 'Sale').sum(:total_bill)
    @sale_amount_total = Sale.where(kind: 'Sale').sum(:amount)
    @sale_discount_total = Sale.where(kind: 'Sale').sum(:discount_price)

    @sale_carraige = Sale.where(kind: 'Sale').group("DATE(created_at)").sum(:carriage)
    @sale_loading = Sale.where(kind: 'Sale').group("DATE(created_at)").sum(:loading)

    @sale_carraige_total = Sale.where(kind: 'Sale').sum(:carriage)
    @sale_loading_total = Sale.where(kind: 'Sale').sum(:loading)


    @sale_ledger_book_debit = Sale.joins(:ledger_book).where(kind: 'Sale').group("DATE(sales.created_at)").sum(:debit)
    @sale_ledger_book_credit = Sale.joins(:ledger_book).where(kind: 'Sale').group("DATE(sales.created_at)").sum(:credit)

    @sale_ledger_book_debit_total = Sale.joins(:ledger_book).where(kind: 'Sale').sum(:debit)
    @sale_ledger_book_credit_total = Sale.joins(:ledger_book).where(kind: 'Sale').sum(:credit)

    @account_debit = Sale.joins(:payments).where(kind: 'Sale').group("DATE(sales.created_at)").sum(:debit)
    @account_credit = Sale.joins(:payments).where(kind: 'Sale').group("DATE(sales.created_at)").sum(:credit)

    @account_debit_total = Sale.joins(:payments).where(kind: 'Sale').sum(:debit)
    @account_credit_total = Sale.joins(:payments).where(kind: 'Sale').sum(:credit)



  end

  def cash_in_hand_audit_report
      @account_balance = Account.group(:title).sum(:amount)
      @account_debit = Account.joins(:payments).group(:title).sum(:debit)
      @account_credit = Account.joins(:payments).group(:title).sum(:credit)
      @account_debit_total = Account.joins(:payments).sum(:debit)
      @account_credit_total = Account.joins(:payments).sum(:credit)
      @account_amount_total = Account.sum(:amount)



      @sys_user_payable_group = SysUser.where('sys_users.balance > 0').group(:name).sum(:balance)
      @sys_user_payable_group_debit = SysUser.joins(:ledger_books).where('sys_users.balance > 0').group(:name).sum(:debit)
      @sys_user_payable_group_credit = SysUser.joins(:ledger_books).where('sys_users.balance > 0').group(:name).sum(:credit)
      @sys_user_payable_group_debit_total = SysUser.joins(:ledger_books).where('sys_users.balance > 0').sum(:debit)
      @sys_user_payable_group_credit_total = SysUser.joins(:ledger_books).where('sys_users.balance > 0').sum(:credit)
      @sys_user_payable_group_total = SysUser.where('balance > 0').sum(:balance)



      @sys_user_receiveable_group = SysUser.where('balance < 0').group(:name).sum(:balance)
      @sys_user_receiveable_group_debit = SysUser.joins(:ledger_books).where('sys_users.balance < 0').group(:name).sum(:debit)
      @sys_user_receiveable_group_credit = SysUser.joins(:ledger_books).where('sys_users.balance < 0').group(:name).sum(:credit)
      @sys_user_receiveable_group_debit_total = SysUser.joins(:ledger_books).where('sys_users.balance < 0').sum(:debit)
      @sys_user_receiveable_group_credit_total = SysUser.joins(:ledger_books).where('sys_users.balance < 0').sum(:credit)
      @sys_user_receiveable_group_total = SysUser.where('balance < 0').sum(:balance)


      @staff_payable_group = Staff.where('balance>0').where(deleted: false).group(:name).sum(:balance)
      @staff_payable_group_debit = Staff.joins(:staff_ledger_books).where('staffs.balance > 0').group(:name).sum(:debit)
      @staff_payable_group_credit = Staff.joins(:staff_ledger_books).where('staffs.balance > 0').group(:name).sum(:credit)
      @staff_payable_group_debit_total = Staff.joins(:staff_ledger_books).where('staffs.balance > 0').sum(:debit)
      @staff_payable_group_credit_total = Staff.joins(:staff_ledger_books).where('staffs.balance > 0').sum(:credit)
      @staff_payable_group_total = Staff.where('balance>0').where(deleted: false).sum(:balance)



      @staff_reciveable_group = Staff.where('balance<0').where(deleted: false).group(:name).sum(:balance)
      @staff_reciveable_group_debit = Staff.joins(:staff_ledger_books).where('staffs.balance < 0').group(:name).sum(:debit)
      @staff_reciveable_group_credit = Staff.joins(:staff_ledger_books).where('staffs.balance < 0').group(:name).sum(:credit)
      @staff_reciveable_group_debit_total = Staff.joins(:staff_ledger_books).where('staffs.balance < 0').sum(:debit)
      @staff_reciveable_group_credit_total = Staff.joins(:staff_ledger_books).where('staffs.balance < 0').sum(:credit)
      @staff_reciveable_group_total = Staff.where('balance<0').where(deleted: false).sum(:balance)

      
      @sale_product_total = SaleItem.joins(:product).where(kind: 'Sale').sum(:total_sale_price)
      @sale_product_group = SaleItem.joins(:product).where(kind: 'Sale').group(:title).sum(:total_sale_price)

      @return_product_total = SaleReturnItem.joins(:product).where(kind: 'SaleReturn').sum(:total_sale_price)
      @expense_total = ExpenseEntry.sum(:amount)
      @sale_close_debit = SaleClose.sum(:debit)
      @sale_close_credit = SaleClose.sum(:credit)
      @expense_total_credit = ExpenseEntry.sum(:credit)
      @investments_debit = Investment.sum(:debit)
      @investments_credit = Investment.sum(:credit)
      @purchase_sale_detail_discount_list = Sale.where(kind: 'Sale').where.not(discount_price:[nil,0]).sum(:discount_price)
      @purchase_sale_detail_vat_list = Sale.where(kind: 'Sale').where.not(vat:[nil,0]).sum(:vat)
      @credit_salary = SalaryDetail.joins(:staff).where('amount>0').outside_vouchers.where(daily_book_id: nil).where.not(id: Payment.where(paymentable_type:"SalaryDetail").pluck(:paymentable_id)).sum(:amount).to_f
      if @pos_setting.sys_type == 'batha' or @pos_setting.sys_type == 'Factory'
        @salary_detail_total = SalaryDetail.joins(staff: :department).where(comment:["Payment Credit",nil]).where.not('departments.id>=4').sum(:amount)+SalaryDetail.joins(staff: :department).where(comment:["Payment Credit",nil]).where('khakar_credit>0').where.not('departments.id=4').sum(:khakar_credit)
      else
        @salary_detail_total = SalaryDetail.joins(staff: :department).where(comment:["Payment Credit",nil]).where.not('departments.id=4').sum(:amount)+SalaryDetail.joins(staff: :department).where(comment:["Payment Credit",nil]).where('khakar_credit>0').where.not('departments.id=4').sum(:khakar_credit)
      end
      
      @purchase_item_total = PurchaseItem.joins(:item).where(kind: 'Purchase').sum(:total_cost_price)
      @purchase_product_total = PurchaseItem.joins(:product).where(kind: 'Purchase').sum(:total_cost_price)

      @total_payable = @sys_user_payable_group_total + @staff_payable_group_total + @sale_product_total +
                       @investments_credit + @expense_total_credit 
      @total_reciveable = @sys_user_receiveable_group_total.abs + @staff_reciveable_group_total.abs + @expense_total +
                          @investments_debit + @salary_detail_total + @credit_salary  + @return_product_total +
                          @purchase_sale_detail_discount_list + @purchase_sale_detail_vat_list + @purchase_item_total + @purchase_product_total

      @cash_in_hand = @total_payable - @total_reciveable

  end

  # POST /reports/carry_product_report_loss (month: the 1st of the loss
  # month). The Product Report's "Add loss to <month> expense" and "Update"
  # buttons: carries that month's loss into the next month as a CarriedLoss,
  # a report line under Expense -- no Expense or Payment, so no account moves.
  # The amount is worked out here again, by the report's own rules over every
  # product and branch, never taken from the page; Update saves a changed
  # figure over the same month's row.
  def carry_product_report_loss
    return carried_loss_refused('You are not allowed to add expenses.') unless carried_loss_permission?

    # Strict: Date.parse reads "junk" as June.
    month = begin
      Date.iso8601(params[:month].to_s).beginning_of_month
    rescue Date::Error
      nil
    end
    return carried_loss_refused('Pick a month to carry.') if month.nil?

    name = month.strftime('%B %Y')
    return carried_loss_refused("#{name} is not over yet.") if month >= Date.current.beginning_of_month

    net = product_report_month_net(month)
    return carried_loss_refused("#{name} has no loss to carry.") unless net.to_f.negative?

    loss = CarriedLoss.find_or_initialize_by(loss_month: month)
    loss.assign_attributes(amount: net.to_f.abs.round(2), user_id: current_user&.id)
    if loss.save
      redirect_back fallback_location: reports_product_report_path, status: :see_other,
                    notice: "#{name}'s loss of #{helpers.number_with_precision(loss.amount, precision: 2, delimiter: ',')} " \
                            "added to #{loss.added_on.strftime('%B %Y')} expense."
    else
      carried_loss_refused(loss.errors.full_messages.to_sentence)
    end
  end

  # DELETE /reports/carried_losses/:id -- the carried loss's Remove button.
  def remove_carried_loss
    return carried_loss_refused('You are not allowed to remove expenses.') unless carried_loss_permission?

    loss = CarriedLoss.find_by(id: params[:id])
    return carried_loss_refused('That carried loss is already removed.') unless loss

    loss.destroy
    redirect_back fallback_location: reports_product_report_path, status: :see_other,
                  notice: "#{loss.loss_month.strftime('%B %Y')}'s loss removed from #{loss.added_on.strftime('%B %Y')} expense."
  end

  private

    # Every sale return line from @created_at_gteq to @created_at_lteq, newest
    # first, for @products_list when a product was picked: the Product Report's
    # Returns tab and both its PDFs.
    # Each line carries bill_discount, its share of the return's discount
    # (BillDiscountShare), so the rows add up to @total_return.
    def product_return_lines
      period = @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day
      # Newest return first, by the return's Voucher date (with_bill_discount
      # joins the return as bill_headers).
      lines = SaleReturnItem.includes(:product, :item, sale_return: :sys_user)
                            .with_bill_discount
                            .select('sale_return_items.*', "#{SaleReturnItem.bill_discount_sql} AS bill_discount")
                            .where(kind: 'SaleReturn', sale_return_id: bills_dated_in(SaleReturn, period))
                            .order(Arel.sql('bill_headers.created_at DESC'), id: :desc)
      @products_list.present? ? lines.where(product_id: @products_list) : lines
    end

    # The ids of +bill_class+'s live bills (Sale, SaleReturn, Purchase) whose
    # Voucher date falls in +period+, for the reports that add up their lines.
    #
    # The voucher form sets the bill's created_at from its Voucher date, but
    # each line keeps the time it was saved. Filtering lines by their own
    # created_at counted a bill entered after its Voucher date (or a line
    # added to an old bill on edit) in the period it was typed in, not the one
    # the voucher lists show it under, so the Product Report's sale total ran
    # ahead of the sales list's for the same dates.
    def bills_dated_in(bill_class, period)
      bill_class.where(created_at: period).select(:id)
    end

    # The Product Report's sale and sale return lines whose bills are dated in
    # +period+, under the page's product filter.
    def product_report_lines(period)
      sale_lines   = SaleItem.where(kind: 'Sale', sale_id: bills_dated_in(Sale, period))
      return_lines = SaleReturnItem.where(kind: 'SaleReturn', sale_return_id: bills_dated_in(SaleReturn, period))
      return [sale_lines, return_lines] if @products_list.blank?

      [sale_lines.where(product_id: @products_list), return_lines.where(product_id: @products_list)]
    end

    # Everything ProductReportHelper#product_report_figures needs for one
    # period: the sale and return line totals and the period's other costs.
    # The report's own period and its "Previous month" both come from here, so
    # the two are worked out by the same rules.
    def product_report_sums(period)
      sale_lines, return_lines = product_report_lines(period)
      salaries = Salary.where(created_at: period)
      {
        total_all: product_line_sums(sale_lines),
        total_return: product_line_sums(return_lines),
        salary: salaries.sum(:paid_salary),
        advance: salaries.sum(Salary.advance_paid_sql),
        expense: ExpenseEntry.where(created_at: period).sum(:amount),
        investment: Investment.where(created_at: period).sum(:debit),
        # The v1 view summed this itself while it drew the rows; the
        # redesigned view only reads @purchase_raw, so without this it always
        # showed 0.
        #
        # Raw items only. PurchaseItem kind 'Purchase' also holds every
        # PRODUCT stock purchase (item_id NULL, product_id set) — on
        # ews_development all 17 lines, 659,252 of it. Those products' cost
        # already reaches the report as COGS when they sell, so counting the
        # purchase too deducted it twice.
        purchase_raw: PurchaseItem.where(kind: 'Purchase', purchase_id: bills_dated_in(Purchase, period))
                                  .where.not(item_id: nil).sum(:total_cost_price),
        # A previous month's loss someone added to this period's expense
        # (CarriedLoss). Report-only: not an ExpenseEntry, so not in :expense.
        carried_losses: CarriedLoss.counted_in(period).order(:loss_month).to_a
      }
    end

    # Why the Product Report does not offer its "Add loss to <month> expense"
    # button (or Update) for @carry_month, the month it covers, or nil when
    # it does. Adding to expense takes the Expenses permission's Create
    # (:permission: no buttons, no note). The loss is the whole business's,
    # so only on every product and branch; and only for a finished month.
    def product_report_carry_blocker
      return :permission unless carried_loss_permission?
      if @products_list.present?
        'Clear the product filter to add this loss to expense.'
      elsif !Current.read_branch_ids.nil?
        'Only the report for all branches can add this loss to expense.'
      elsif history_floor
        'Only a user who sees the whole history can add this loss to expense.'
      elsif @carry_month >= Date.current.beginning_of_month
        "#{@carry_month.strftime('%B %Y')} is not over yet."
      end
    end

    def carried_loss_refused(message)
      redirect_back fallback_location: reports_product_report_path, status: :see_other, alert: message
    end

    def carried_loss_permission?
      permission = module_permission_for('expenses')
      permission.present? && !permission.is_hidden && check_can_create(permission)
    end

    # The whole business's net profit or loss for the month starting +month+,
    # by the Product Report's own rules, with any loss carried into it.
    def product_report_month_net(month)
      @products_list = nil
      sums = product_report_sums(month.beginning_of_day..month.end_of_month.end_of_day)
      helpers.product_report_figures(sums)[:t_net_profit]
    end

    # The Product Report's sums over +lines+ (SaleItem or SaleReturnItem):
    # quantity, cost, sale, discount (with each line's share of its bill's)
    # and GST, one row per product titled by it when +by_product+.
    def product_line_sums(lines, by_product: false)
      table = lines.table_name
      sums = %w[quantity total_cost_price total_sale_price].map { |col| "SUM(#{table}.#{col})" } +
             ["SUM(#{lines.bill_discount_sql})", "SUM(#{table}.gst_amount)"]
      lines = lines.with_bill_discount
      if by_product
        lines = lines.left_joins(:product).group("#{table}.product_id").order('products.title asc')
        sums.unshift('products.title')
      end
      lines.pluck(*sums.map { |sql| Arel.sql(sql) })
    end

    # day_check's search form names the legacy lines (q[purchase_sale_items_...]);
    # the split vouchers name their own.
    def day_check_query(lines)
      params[:q]&.to_unsafe_h&.transform_keys { |key| key.sub(/\Apurchase_sale_items_/, "#{lines}_") }
    end

    def activated_list(model_name)
      @q = model_name.constantize.where(terminated: false, deleted: false).ransack(params[:q])
      @q.result
    end

    def deleted_list(model_name)
      @q = model_name.constantize.where(deleted: true).ransack(params[:q])
      @q.result
    end

    def terminated_list(model_name)
      @q = model_name.constantize.where(terminated: true).ransack(params[:q])
      @q.result
    end
end

def chart_of_account_analytics

  @user_group_count = SysUser.where('balance > 0').group('user_group').count
  @u_group_keys = @user_group_count.keys&.compact&.map { |a| a.gsub(' ', '-') }
  @u_group_count = @user_group_count.values

  @user_group_balance = SysUser.where('balance > 0').group('user_group').sum(:balance)
  @u_balance_keys = @user_group_balance.keys&.compact&.map { |a| a.gsub(' ', '-') }
  @u_balance_count = @user_group_balance.values

  @staff_dep_count = Staff.joins(:department).where('balance > 0').group('departments.title').count
  @dep_keys = @staff_dep_count.keys&.compact&.map { |a| a.gsub(' ', '-') }
  @dep_values = @staff_dep_count.values

  @staff_dep_balance = Staff.joins(:department).where('balance > 0').group('departments.title').sum(:balance)
  @staff_dep_sorted = @staff_dep_balance&.map { |a| [a.first, a.last.to_f] }.to_h
  @staff_balance_keys = @staff_dep_sorted.keys&.compact&.map { |a| a.gsub(' ', '-') }
  @staff_balance_values = @staff_dep_sorted.values

end
