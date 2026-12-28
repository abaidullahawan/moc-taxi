class DashboardController < ApplicationController
  # The figures are the user's branches' (BranchReadScope).
  reads_in_branches
  include DashboardAnalytics
  include DashboardCrm
  include DashboardBatha
  include DashboardColdStorage
  include DashboardFastFood
  include DashboardMobileShop
  before_action :check_access, except: [:subscription, :monthly_subscription]

  def index

    @current_year = Time.current.year
    @current_month = Time.current.month
    @current_day = Time.current.day
    redirect_to maintenances_path(sale: true) if current_user.visitor? and @pos_setting.sys_type == "Taxi"
    return if performed?

    # A system operator's dashboard is the platform, whichever tenant they are
    # signed into — so this comes before the CRM branch. See DashboardRole.
    if dashboard_role == :system_operator && request.format.html?
      @role_dashboard = role_dashboard_payload
      return
    end

    # CRM-catalogue tenants leave here. Everything below this point queries
    # purchase_sale_details, purchase_sale_items, products, expense_entries and
    # keepr_postings, all of which are empty on a CRM tenant — roughly 40
    # aggregates that each return 0 and feed panels that then render nothing.
    # V2::Analytics::FinancialOverviewPayload at the foot of this action is the
    # expensive one (it joins revenue to COGS) and is skipped for the same
    # reason, which is also why @financial_overview stays nil here: the shared
    # analytics partials are already guarded on its presence.
    #
    # See DashboardHelper::DASHBOARD_CATALOGUE_BY_SYS_TYPE.
    if dashboard_crm? && request.format.html?
      # The hero's Filter menu (dashboard/crm/_summary_cards). Only a ?range=
      # narrows the panels to a cohort; with none the dashboard stays the
      # standing view of the whole book it has always shown, rather than
      # silently defaulting to SummaryRange's "This month".
      if params[:range].present?
        @range = V2::Analytics::SummaryRange.from_params(params, earliest: -> { Lead.minimum(:created_at) })
      end
      @crm = crm_dashboard_payload(range: @range)
      return
    end

    # Staff, salesmen, editors, team members and visitors get their own page
    # rather than the money dashboard below, and leave before it is computed.
    # Owners and admins carry on. See DashboardRole.
    #
    # Staff also get the owner's two rows of today cards (sales / purchases /
    # expenses / confirmations, then paid / received / payable / receivable),
    # so their figures are loaded here; nothing else of the money dashboard is.
    if role_dashboard? && request.format.html?
      load_today_cards(period: 'today') if dashboard_role == :staff
      @role_dashboard = role_dashboard_payload
      return
    end
    # Per-product day/yesterday breakdowns — four grouped aggregates over
    # purchase_sale_items (~18ms), read by exactly one template:
    # dashboard/oil_station/_dashborad_modules.html.erb. Every other tenant
    # computed them and rendered nothing.
    if pos_setting_sys_type == 'OilStation' || !request.format.html?
      today_lines = VoucherQuery.lines.map { |lines| lines.where(created_at: Date.today.all_day) }
      yesterday_lines = VoucherQuery.lines.map { |lines| lines.where(created_at: 1.day.ago.all_day) }
      @sales_by_product_today = VoucherQuery.group_sum(today_lines, :product_id, :total_sale_price)
      @sales_by_product_yesterday = VoucherQuery.group_sum(yesterday_lines, :product_id, :total_sale_price)
      @quantity_by_product_today = VoucherQuery.group_sum(today_lines, :product_id, :quantity)
      @quantity_by_product_yesterday = VoucherQuery.group_sum(yesterday_lines, :product_id, :quantity)
    end

    @product_count=Product.count
    @cms_user_count=SysUser.where(for_crms: [true, false]).count
    @sys_user_count=SysUser.where(for_crms: [false, nil]).count
    @total_sale_slips = Sale.where(kind: 'Sale').count
    @total_purchase_slips = Purchase.where(kind: 'Purchase').count
    @total_expense_slips = ExpenseEntry.count
    @total_follow_ups = FollowUp.count
    @follow_up_count = FollowUp.where(created_at: Time.current.all_day).count
    @total_compaigns = Compaign.count

    # The two rows of today cards (dashboard/pos/_kpi_cards, _stats_cards).
    load_today_cards
    @staff_count=Staff.count
    @marker_count = Marker.count
    @users_by_company_type = User.select('company_type, count(*) as count, GROUP_CONCAT(id) as ids_csv, GROUP_CONCAT(name) as names_csv')
                         .group(:company_type).map do |group|
                                                {
                                                  company_type: group.company_type,
                                                  count: group.count,
                                                  ids: group.ids_csv.split(','),
                                                  names: group.names_csv.split(',')
                                                }
                                              end
    @total_company_types = User.group(:company_type).count
    @company_type_count = @total_company_types.keys.count
    @users_by_type_count = @total_company_types.values.sum

    # Plans of live orders only: an archived order keeps its plans, but nothing
    # on them is due until it is restored.
    archived_plans = PropertyPlan.where(sale_order_id: SaleOrder.only_deleted.select(:id))
                                 .or(PropertyPlan.where(purchase_order_id: PurchaseOrder.only_deleted.select(:id)))
    @due_advance = PropertyPlan.where(sale_order_id: SaleOrder.select(:id)).or(PropertyPlan.where(purchase_order_id: PurchaseOrder.select(:id))).where(due_status:[nil, PropertyPlan.due_statuses["Unpaid"]]).where('due_date <= ?', Date.today).sum(:advance)
    @due_installment = PropertyInstallment.where.not(property_plan_id: archived_plans.select(:id)).where(due_status:[nil, PropertyPlan.due_statuses["Unpaid"]]).where('due_date <= ?', Date.today).sum(:installment_price)

    @in_ord_count = OrderQuery.of_type('Inward').count
    @out_ord_count = OrderQuery.of_type('Outward').count
    @in_cold_storage_count = Purchase.where(kind: 'InWard').count
    @out_cold_storage_count = Sale.where(kind: 'OutWard').count

    # product_ids = OrderItem.joins(:order).where(orders: { status: %w[Clear Order UnClear UnPrint Printed] })
    #                        .select(:product_id).distinct.pluck(:product_id)
    # @total_canceled = Product.joins(:orders).where.not(id: product_ids).where('product.orders.status': 'Cancel')
    @total_canceled = Product.canceled_plot
    # .distinct, not .uniq. Relation has no #uniq, so it fell through to Array
    # and every one of these loaded the full join result into Ruby objects
    # before deduplicating. secure_plot alone materialised 208,594 Products to
    # count 3,112 of them; between them these four lines were ~14s of the
    # ~20s this action took, and the bulk of the worker's 2.8GB heap.
    # Every consumer of these four only ever calls .count, so counting in SQL
    # returns the identical number.
    @total_booked=Product.booked_plot.distinct
    @total_reserved=Product.secure_plot.distinct
    @total_remaning=Product.open_plot.distinct
    @total_only_booked=Product.only_booked_plot
    @total_transfer=Remark.where(remark_type:'Transfer')
    @total_orders = OrderQuery.total(&:count)
    start_time = Time.current.change(hour: 12, min: 0, sec: 0)
    end_time = start_time.end_of_day
    @total_orders_today = OrderQuery.total { |orders| orders.where(created_at: start_time..end_time).count }
    @sticky_notes = StickyNote
    @q = Account.ransack(params[:q])
    @accounts=@q.result(distinct: true)
    if pos_type_batha
      @q = Product.ransack(params[:q])
    else
      @q = Product.where('stock>0').ransack(params[:q])
    end
    if @q.result.count > 0
      @q.sorts = ['item_type_id desc', 'title asc'] if @q.sorts.empty?
    end
    if params[:q].present?
      @title = params[:q][:item_type_title_or_title_or_code_cont]
      @code = params[:q][:title_cont]
      @item_type = params[:q][:item_type_cont]
    end
    @account_title =Account.all

    @today_credit = LedgerBook.where(created_at: DateTime.now.to_date.beginning_of_day..DateTime.now.to_date.end_of_day).sum(:credit)
    @today_debit = LedgerBook.where(created_at: DateTime.now.to_date.beginning_of_day..DateTime.now.to_date.end_of_day).sum(:debit)
    @customer_debit=LedgerBook.joins(:sys_user).where.not('sys_users.user_group': ["Both","Supplier"]).where(created_at: DateTime.now.to_date.beginning_of_day..DateTime.now.to_date.end_of_day).ransack().result.sum(:debit)
    @supplier_credit=LedgerBook.joins(:sys_user).where('sys_users.user_group': ["Both","Supplier"]).where(created_at: DateTime.now.to_date.beginning_of_day..DateTime.now.to_date.end_of_day).ransack().result.sum(:credit)

    # Stock, salary and combine feed templates only the .js and .pdf formats
    # render (index.js.erb, stock_by_category, the combine report). Each is a
    # multi-query aggregate, so computing them for an HTML request paid for
    # three payloads nothing on the page could display.
    unless request.format.html?
      @stock_chart_data = get_data_for_stock_report
      @salary_chart_data = salary_report_chart_data
      @combine_chart_data = combine_report_chart_data
    end

    # Brick-production aggregates (pathair / khakar / jalai / nakasi / bharai).
    # Read only by the batha_production dashboard body and its partials, but
    # computed for every tenant: ~40 grouped DailyBook / SalaryDetail sums per
    # request that no other dashboard renders. Moved inside the pos_type_batha
    # branch below, which already guarded the second half of the same block.
    if @pos_type_batha=pos_type_batha
      @pathair_kachi_day = DailyBook.joins(:salary_details).where(daily_books: {department_id: 1}).where('extract(year  from salary_details.created_at) = ? AND extract(month  from salary_details.created_at) = ? ',Date.current.year, Date.current.month).group('(EXTRACT(YEAR FROM salary_details.created_at))').group('(EXTRACT(MONTH FROM salary_details.created_at))').group('(EXTRACT(DAY FROM salary_details.created_at))').sum('salary_details.raw_quantity')
      @pathair_kachi_month = DailyBook.joins(:salary_details).where(daily_books: {department_id: 1}).where('extract(year  from salary_details.created_at) = ? AND extract(month  from salary_details.created_at) = ? ',Date.current.year, Date.current.month).group('(EXTRACT(YEAR FROM salary_details.created_at))').group('(EXTRACT(MONTH FROM salary_details.created_at))').sum('salary_details.raw_quantity')
      @pathair_kachi_year = DailyBook.joins(:salary_details).where(daily_books: {department_id: 1}).group('(EXTRACT(YEAR FROM salary_details.created_at))').sum('salary_details.raw_quantity')

      @khakar_kachi_day = DailyBook.joins(:salary_details).where(daily_books: {department_id: 2}).where('extract(year  from salary_details.created_at) = ? AND extract(month  from salary_details.created_at) = ? ',Date.current.year, Date.current.month).group('(EXTRACT(YEAR FROM salary_details.created_at))').group('(EXTRACT(MONTH FROM salary_details.created_at))').group('(EXTRACT(DAY FROM salary_details.created_at))').sum('salary_details.khakar_quanity')
      @khakar_kachi_month = DailyBook.joins(:salary_details).where(daily_books: {department_id: 2}).where('extract(year  from salary_details.created_at) = ? AND extract(month  from salary_details.created_at) = ? ',Date.current.year, Date.current.month).group('(EXTRACT(YEAR FROM salary_details.created_at))').group('(EXTRACT(MONTH FROM salary_details.created_at))').sum('salary_details.khakar_quanity')
      @khakar_kachi_year = DailyBook.joins(:salary_details).where(daily_books: {department_id: 2}).group('(EXTRACT(YEAR FROM salary_details.created_at))').sum('salary_details.khakar_quanity')





      @products_list = Product.all
      @items =Product.where('stock>0')
      @products = @q.result(distinct: true).page(params[:page])
      @total_stock = @items.sum(:stock)
      @total_cprice = @items.sum('stock*cost')
      @total_sprice = @items.sum('stock*sale')






      @book_date_gteq = Date.today.prev_occurring(:thursday)
      @book_date_lteq = DateTime.now








      @departments=Department.all
      @raw_products = RawProduct.all
      if params[:q].present?
        @department = params[:q][:department_id]
        @book_date_gteq = params[:q][:book_date_gteq] if params[:q][:book_date_gteq].present?
        @book_date_lteq = params[:q][:book_date_lteq] if params[:q][:book_date_lteq].present?
      end

      @s = DailyBook.includes(:salary_details).where(book_date: @book_date_gteq.to_date.beginning_of_day..@book_date_lteq.to_date.end_of_day,department_id: @departments&.first&.id).ransack()
      @k = DailyBook.includes(:salary_details).where(created_at: @book_date_gteq.to_date.beginning_of_day..@book_date_lteq.to_date.end_of_day,department_id: @departments&.second&.id).ransack()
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

      #nakasi Sum Data
    end
    #  @revenue=Hash.new
    #  (1..12).each do |i|
      #  @paid_to_month == 0 ? @paid_to_month = 12 : @paid_to_month
    #    @revenue[Date::ABBR_MONTHNAMES[@paid_to_month.to_f]] =
    #    DailyBook.where("extract(month from created_at)=? AND extract(year from created_at) = ?",@paid_to_month, @paid_to_year).where(department_id: @departments.first.id).RawProduct.sum(:raw_quantity)
    #    @paid_to_month = @paid_to_month - 1
    #    @paid_to_month == 0 ? @paid_to_year = @paid_to_year-1 : @paid_to_year
    #  end
    #  @revenue=@revenue.to_a.reverse.to_h
    #  if params[:from].present?
    #    @paid_to_month = params[:from][:month].present? ? params[:from][:month].to_i : Date.today.month
    #    @paid_to_year =  params[:from][:year].present? ? params[:from][:year].to_i : Date.today.year
    #  else
    #    @paid_to_month = Date.today.month
    #    @paid_to_year = Date.today.year
    #  end

    @remarks_count = Remark.all.count

    if params[:pdf_submit].present?
      @q = Product.where('stock>0').ransack(params[:q])
      if @q.result.count > 0
        @q.sorts = ['item_type_id desc', 'title asc'] if @q.sorts.empty?
      end
      @products = @q.result
      @products_sale_total =  PurchaseItem.where(kind: 'Purchase').sum(:total_cost_price)
      request.format = 'pdf'
      respond_to do |format|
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
          encoding: "UTF-8",
          footer:  {             # optional, use 'pdf_plain' for a pdf_plain.html.pdf.erb file, defaults to main layout
            right: '[page] of [topage]'},
          show_as_html: (params[:debug].present? || false)
        end
      end
    elsif params[:mobile_pdf_submit].present?
      @q = Product.where('stock>0').ransack(params[:q])
      if @q.result.count > 0
        @q.sorts = ['item_type_id asc', 'title asc'] if @q.sorts.empty? && @pos_setting.sys_type != "MobileShop"
      end
      @products = @q.result
      @products_sale_total =  PurchaseItem.where(kind: 'Purchase').sum(:total_cost_price)
      request.format = 'pdf'
      respond_to do |format|
        format.html
        format.pdf do
          @pos_setting=PosSetting.first
          render pdf: "index_mobile",
          layout: 'index_mobile.pdf',
          page_size: 'A4',
          margin_top: '0',
          margin_right: '0',
          margin_bottom: '0',
          margin_left: '0',
          encoding: "UTF-8",
          footer:  {             # optional, use 'pdf_plain' for a pdf_plain.html.pdf.erb file, defaults to main layout
            right: '[page] of [topage]'},
          show_as_html: (params[:debug].present? || false)
        end
      end
    end

    # Analytics sections (executive overview, sales, expenses, profitability,
    # inventory, receivables, purchases). One payload object rather than more
    # ivars here: the panels share a period window and the same revenue/COGS
    # join, so computing them together avoids re-running it per panel.
    #
    # HTML only — the .js and .pdf formats below render legacy templates that
    # do not reference it, and the aggregate cost is not worth paying there.
    if request.format.html?
      # ?period= is set by both the Financial overview's period switch and the
      # hero's Filter menu (dashboard/pos/_summary_cards), which can also send
      # period=custom with from/to. The payload validates all three.
      @financial_overview = V2::Analytics::FinancialOverviewPayload.call(
        period: params[:period].presence || '30d', from: params[:from], to: params[:to]
      )
      @analytics_period = @financial_overview[:period]

      # Kiln production (Pathair → Khakar → firing → Nakasi) for the
      # batha_production dashboard. On top of the financial overview rather
      # than instead of it: a kiln still invoices its sales, so the money
      # sections apply unchanged. Own period param (kiln_period) so switching
      # one window does not reset the other.
      if dashboard_batha?
        @batha_period = DashboardBatha::BATHA_PERIODS.key?(params[:kiln_period].to_s) ? params[:kiln_period].to_s : DashboardBatha::BATHA_DEFAULT_PERIOD
        @batha = batha_dashboard_payload(@batha_period)
      end

      # Cold storage: rooms, lots, rent. Own period param (store_period) for
      # the same reason as kiln_period above.
      if dashboard_cold_storage?
        @store_period = DashboardColdStorage::STORE_PERIODS.key?(params[:store_period].to_s) ? params[:store_period].to_s : DashboardColdStorage::STORE_DEFAULT_PERIOD
        @store = cold_storage_dashboard_payload(@store_period)
      end

      # Fast food: the floor, the kitchen and the service. Own period param
      # (rst_period); nil when the restaurant module is off, which leaves
      # the plain POS body.
      if dashboard_fast_food?
        @restaurant_period = DashboardFastFood::RESTAURANT_PERIODS.key?(params[:rst_period].to_s) ? params[:rst_period].to_s : DashboardFastFood::RESTAURANT_DEFAULT_PERIOD
        @restaurant = restaurant_dashboard_payload(@restaurant_period)
      end

      # Mobile shop: sales by brand and model, the serials on the shelf and
      # how long they have sat. Own period param (shop_period), like the
      # three above.
      if dashboard_mobile_shop?
        @shop_period = DashboardMobileShop::SHOP_PERIODS.key?(params[:shop_period].to_s) ? params[:shop_period].to_s : DashboardMobileShop::SHOP_DEFAULT_PERIOD
        @shop = mobile_shop_dashboard_payload(@shop_period)
      end
    end

    # The POS dashboard renders Bootstrap-free (Tailwind + vanilla JS). That is
    # decided in layouts/application.html.erb via
    # ApplicationController#tailwind_shell?, not here, so this action keeps its
    # original shape and the .js / .pdf formats are untouched.
    respond_to do |format|
      format.js
      format.pdf
      format.html
    end

  end

  # Wage lines in the financial calendar. Admins get the calendar without them
  # (DashboardRole); the roles with a dashboard of their own are never shown
  # the calendar, so they are not served its figures either.
  CALENDAR_WAGE_KEYS = %i[salary staff_ledger_debit staff_ledger_credit].freeze

  def calendar
    return head(:forbidden) if role_dashboard?

    payload = dashboard_calendar_payload(params)
    unless dashboard_shows_profit?
      payload[:calendar].each_value { |day| day.except!(*CALENDAR_WAGE_KEYS) }
    end

    respond_to do |format|
      format.json { render json: payload }
    end
  end

  def export
    company_name = RequestStore.store[:company_type]

    if Rails.configuration.database_configuration.key?("#{Rails.env}_#{company_name}")
      DbBackupJob.perform_later(company_name)
      redirect_to dashboard_path, notice: 'Backup started. It will appear in Database Backups shortly.'
    else
      redirect_to dashboard_path, alert: "Unknown company type '#{company_name}' - no backup was started."
    end
  end

  def stock_by_category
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
    @q=Product.ransack()
    @products = @q.result(distinct: true)
    @stock_report=Hash.new
    @stock_by_category=Product.group(:item_type_id,:product_category_id,:product_sub_category_id).sum(:stock)
    @stock_by_category.each_with_index do |product,index|
      @stock_report[index]=
      product.first.first.present? ? ItemType.find(product.first.first).title : '',
      product.first.second.present? ? ProductCategory.find(product.first.second).title : '',
      product.first.third.present? ? ProductSubCategory.find(product.first.third).title : '',
      product.last,
      PurchaseItem.where("extract(month from created_at)=? AND extract(year from created_at)=?",@paid_to_month,@paid_to_year).where(product_id: Product.where(item_type_id:product.first.first,product_category_id:product.first.second,product_sub_category_id:product.first.third).pluck(:id),kind: 'Purchase').sum(:quantity),
      SaleItem.where("extract(month from created_at)=? AND extract(year from created_at)=?",@paid_to_month,@paid_to_year).where(product_id: Product.where(item_type_id:product.first.first,product_category_id:product.first.second,product_sub_category_id:product.first.third).pluck(:id),kind: 'Sale').sum(:quantity)
    end
  end
  def raw_material
    @q = Item.ransack(params[:q])
    if @q.result.count > 0
      @q.sorts = 'id asc' if @q.sorts.empty?
    end
    if params[:q].present?
      @title = params[:q][:title_cont]
      @code = params[:q][:code_cont]
    end
    @items = @q.result(distinct: true).page(params[:page])
  end

  private

  # Figures for the KPI grid and stats bar (dashboard/pos/_kpi_cards,
  # _stats_cards, and the taxi copies). The window matches the dashboard
  # Filter (?period= / custom from+to), defaulting to 30d like
  # FinancialOverviewPayload. Staff dashboards pass period: 'today'.
  def load_today_cards(period: nil, from: nil, to: nil)
    from = from.presence || params[:from]
    to   = to.presence || params[:to]
    period = period.presence || params[:period].presence
    period = 'custom' if period.blank? && from.present? && to.present?
    period ||= '30d'

    @dashboard_kpi_window = V2::Analytics::FinancialOverviewPayload.window_info(
      period: period, from: from, to: to
    )
    win = @dashboard_kpi_window
    cur_range  = win[:from].beginning_of_day..win[:to].end_of_day
    prev_range = win[:prev_from].beginning_of_day..win[:prev_to].end_of_day

    @total_expense_today     = ExpenseEntry.where(created_at: cur_range).count
    @total_expense_yesterday = ExpenseEntry.where(created_at: prev_range).count
    @total_exp_today         = ExpenseEntry.where(created_at: cur_range).sum(:amount)
    @total_exp_yesterday     = ExpenseEntry.where(created_at: prev_range).sum(:amount)

    # Taxi still books on purchase_sale_details; POS uses the split Sale table.
    if pos_setting_sys_type == 'Taxi'
      sale_cur  = PurchaseSaleDetail.where(created_at: cur_range, transaction_type: 'Sale')
      sale_prev = PurchaseSaleDetail.where(created_at: prev_range, transaction_type: 'Sale')
      purch_cur  = PurchaseSaleDetail.where(created_at: cur_range, transaction_type: 'Purchase')
      purch_prev = PurchaseSaleDetail.where(created_at: prev_range, transaction_type: 'Purchase')
      sale_date_col   = 'purchase_sale_details.created_at'
      purch_date_col  = sale_date_col
      expense_date_col = 'expense_entries.created_at'
    else
      sale_cur  = Sale.where(created_at: cur_range, kind: 'Sale')
      sale_prev = Sale.where(created_at: prev_range, kind: 'Sale')
      purch_cur  = Purchase.where(created_at: cur_range, kind: 'Purchase')
      purch_prev = Purchase.where(created_at: prev_range, kind: 'Purchase')
      sale_date_col   = 'sales.created_at'
      purch_date_col  = 'purchases.created_at'
      expense_date_col = 'expense_entries.created_at'
    end

    @total_sale                   = sale_prev.sum(:total_bill)
    @total_installment            = sale_prev.sum(:amount)
    @total_receipt                = sale_prev.count
    @total_sale_today             = sale_cur.sum(:total_bill)
    @total_installment_today      = sale_cur.sum(:amount)
    @total_receipt_today          = sale_cur.count

    @total_purchase               = purch_prev.sum(:total_bill)
    @total_purchase_receipt       = purch_prev.count
    @total_purchase_today         = purch_cur.sum(:total_bill)
    @total_purchase_receipt_today = purch_cur.count

    @transfer = Payment.excluding_bill_accounts
                       .where(confirmable: nil, created_at: cur_range)
                       .count

    @supplier_debit  = LedgerBook.joins(:sys_user).where('sys_users.user_group': %w[Both Supplier])
                                 .where(created_at: cur_range).sum(:debit)
    @customer_credit = LedgerBook.joins(:sys_user).where.not('sys_users.user_group': %w[Both Supplier])
                                 .where(created_at: cur_range).sum(:credit)
    @t_credit = @customer_credit.to_f
    @t_debit  = @supplier_debit.to_f

    @payable    = period_credit_outstanding(purch_cur)
    @receivable = period_credit_outstanding(sale_cur)

    if pos_setting_sys_type == 'Taxi'
      sale_spark_scope  = PurchaseSaleDetail.where(transaction_type: 'Sale')
      purch_spark_scope = PurchaseSaleDetail.where(transaction_type: 'Purchase')
    else
      sale_spark_scope  = Sale.where(kind: 'Sale')
      purch_spark_scope = Purchase.where(kind: 'Purchase')
    end

    @sale_chart_data = {
      trailing: period_daily_series(sale_spark_scope, :total_bill, sale_date_col, win[:from], win[:to])
    }
    @purchase_chart_data = {
      trailing: period_daily_series(purch_spark_scope, :total_bill, purch_date_col, win[:from], win[:to])
    }
    @expense_chart_data = {
      trailing: period_daily_series(ExpenseEntry.all, :amount, expense_date_col, win[:from], win[:to])
    }
  end

  CREDIT_OUTSTANDING_EXPR =
    'GREATEST(COALESCE(total_bill, 0) - COALESCE(amount, 0), 0)'.freeze

  # Uncollected / unpaid portion on invoices in the selected window (not the
  # whole-party ledger snapshot, which does not move when the preset length
  # changes but the end date stays today).
  def period_credit_outstanding(relation)
    model = relation.klass
    expr = if model.column_names.include?('remaining_balance')
             "COALESCE(remaining_balance, #{CREDIT_OUTSTANDING_EXPR})"
           else
             CREDIT_OUTSTANDING_EXPR
           end
    relation.sum(Arel.sql(expr)).to_f
  end
end
