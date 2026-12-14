# frozen_string_literal: true

# staffs Controller
class V2::Zerobase::StaffsController < ApplicationController
    include PdfCsvGeneralMethod
    include V2::Concerns::StaffAnalytics

    before_action :check_access
    before_action :set_per_page_pagination, only: %i[index payable receiveable]
    before_action :set_basic_data
    before_action :set_model_object, only: %i[show edit update destroy analytics]
    before_action :set_edit_new_data, only: %i[new create edit]
    before_action :account_sums, only: %i[index payable receiveable]


    require 'tempfile'
    require 'csv'
    # GET /staffs
    # GET /staffs.json
    def index
        
        @options_for_select = @model_name.constantize.all
        @options_for_archive_select = @model_name.constantize.only_deleted

        # Prepare query with product count using Ransack
        @q = @model_name.constantize
            .ransack(params[:q])
       
        build_dealer_query
        set_staff_data

        @deleted = @model_name.constantize.only_deleted
            .ransack(params[:d], search_key: :d)
        # Default sorting if none provided
        @q.sorts = 'id asc' if @q.sorts.empty? && @q.result.any?
        @deleted.sorts = 'id asc' if @deleted.sorts.empty? && @deleted.result.any?

        # Paginated item types result
        @model_listing = @q.result.page(params[:page]).per(@custom_pagination)
        @deleted_data = @deleted.result.page(params[:page]).per(@custom_pagination)

        @table_totals = calculate_table_totals(@model_listing, @account_sums)
        # The archived tab renders the same table partial, which needs its own
        # footer figures for the rows on that page.
        @deleted_totals = calculate_table_totals(@deleted_data, @account_sums)

        # Fetch templates for CSV and PDF
        @csv_templates = CsvTemplate.where(table_name: @table_name)
        @pdf_templates = PdfTemplate.where(table_name: @table_name)

        @reports = Report.where(report_model: @table_name)

        @payable_total   = @model_name.constantize.where("balance > 0").ransack(params[:q]).result.count
        @receivable_total = @model_name.constantize.where("balance < 0").ransack(params[:q]).result.count
        @deleted_total=@deleted.result.count
        @model_listing_total=@q.result.count

        # Handle downloads and exports
        download_csv_file(table_name: @table_name, method_name: 'index', controller_name: "#{@table_name}_controller") if request[:csv].present?
        if params[:pdf].present?
          prepare_staffs_index_pdf_data
          download_pdf_file(table_name: @table_name, method_name: 'index', controller_name: "#{@table_name}_controller")
        end
        # send_email_file if params[:email].present?
        export_file if params[:export_data].present?  
        @company_type = super_admin_company_name

        pdf_paths = export_file_paths(:pdf, "#{@table_name}_controller")
        csv_paths = export_file_paths(:csv, "#{@table_name}_controller")

        @all_files = (pdf_paths + csv_paths)

        @all_files = (pdf_paths + csv_paths)
        .sort_by { |path| File.mtime(path) }
        .reverse
        .map { |path| File.basename(path) }

    end

    def payable
        @options_for_select_payable = @model_name.constantize.where(deleted: false).where("balance > 0")

        @departments=Department.all
        @q = @model_name.constantize.where(deleted: false).where("balance > 0").ransack(params[:q])
        
        if @q.result.count > 0
             @q.sorts = ['department_id asc','name asc'] if @q.sorts.empty?
        end
        if params[:q].present?
            @name = params[:q][:id_eq]
            @department=params[:q][:department_id_in]
        end
        @staff_names=@model_name.constantize.all
        @model_listing = @q.result(distinct: true).page(params[:page]).per(@custom_pagination)
        @table_totals = calculate_table_totals(@model_listing, @account_sums)

        @staffs_pays = Salary.where("extract(month from created_at) = ? AND extract(year from created_at) = ? AND staff_id IN (?)", Date.today.month, Date.today.year,Staff.pluck(:id)).where(:payment_type=>0)
        @reports = Report.where(report_model: @table_name)
        download_csv_file(table_name: @table_name, method_name: 'payable', controller_name: "#{@table_name}_controller") if request[:csv].present?
        download_pdf_file(table_name: @table_name, method_name: 'payable', controller_name: "#{@table_name}_controller") if params[:pdf].present?
        # The export redirected back to the page; rendering too raised DoubleRenderError.
        return if performed?

        respond_to do |format|
            format.js
            format.html
        end
    end

    def receiveable
        # set_per_page_pagination
        @options_for_select_receiveable = @model_name.constantize.where(deleted: false).where("balance < 0")

        @departments=Department.all
        @q = @model_name.constantize.where(deleted: false).where("balance < 0").ransack(params[:q])
        if @q.result.count > 0
            @q.sorts = ['department_id asc','name asc'] if @q.sorts.empty?
        end
        if params[:q].present?
            @name = params[:q][:id_eq]
            @department=params[:q][:department_id_in]
        end
        @staff_names=@model_name.constantize.all
        @model_listing = @q.result(distinct: true).page(params[:page]).per(@custom_pagination)
        @table_totals = calculate_table_totals(@model_listing, @account_sums)
        @staffs_pays = Salary.where("extract(month from created_at) = ? AND extract(year from created_at) = ? AND staff_id IN (?)", Date.today.month, Date.today.year,Staff.pluck(:id)).where(:payment_type=>0)
        
        @reports = Report.where(report_model: @table_name)

        
        download_csv_file(table_name: @table_name, method_name: 'receiveable', controller_name: "#{@table_name}_controller") if request[:csv].present?
        download_pdf_file(table_name: @table_name, method_name: 'receiveable', controller_name: "#{@table_name}_controller") if params[:pdf].present?
        # The export redirected back to the page; rendering too raised DoubleRenderError.
        return if performed?

        respond_to do |format|
            format.js
            format.html
        end
    end

  def dasti
    @departments=Department.all
    @q = @model_name.constantize.where(deleted: false).ransack(params[:q])
    if @q.result.count > 0
      @q.sorts = ['department_id asc','name asc'] if @q.sorts.empty?
    end
    if params[:q].present?
      @name = params[:q][:id_eq]
      @department=params[:q][:department_id_in]
    end
    @staff_names=@model_name.constantize.all
    @staffs = @q.result(distinct: true).page(params[:page]).per(50)
    @staffs_pays = Salary.where("extract(month from created_at) = ? AND extract(year from created_at) = ? AND staff_id IN (?)", Date.today.month, Date.today.year,Staff.pluck(:id)).where(:payment_type=>0)
    if params[:submit_pdf]
      request.format = 'pdf'
      @staffs_pdf = @q.result(distinct: true)
      respond_to do |format|
        format.html
        format.pdf do
          render pdf: "index_staff_wise",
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
    end
  end




    # GET /staffs/1
    # GET /staffs/1.json
    # GET /staffs/1
    def show
        @versions = PaperTrail::Version
        .where(item_type: @model_name, item_id: @model_object.id)
        .order(created_at: :desc)
        .limit(20)

        user_ids = @versions.pluck(:whodunnit).uniq.compact
        users = User.where(id: user_ids).pluck(:id, :name)
        @user_list = users.to_h

        @detail_reports = @model_name.constantize.all.where(staff_id: @model_object.id)

        @recent_transactions = StaffLedgerBook.where(staff_id: @model_object.id).order(created_at: :desc).limit(7)

        
         # ---- Filters ----
        @filter_by_year   = params[:year].presence
        @filter_by_month  = params[:month].presence
        @filter_by_day    = params[:day].presence

        if @filter_by_year && @filter_by_month && @filter_by_day
            full_day_report
        elsif @filter_by_year && @filter_by_month
            full_monthly_report
        elsif @filter_by_year
            full_month_report
        else
            full_year_report
        end
    end

    def analytics
        respond_to do |format|
            format.json { render json: staff_analytics_payload(params) }
        end
    end

    # GET /staffs/new
    def new
        @model_object = @model_name.constantize.new

        @model_object.build_contact
        @model_object.chart_of_account_links.build
    end

    # GET /staffs/1/edit
    def edit
        @model_object.build_contact
        @model_object.chart_of_account_links.build
    end

    # POST /staffs
    # POST /staffs.json
    def create
        @model_object = @model_name.constantize.new(model_object_params)  
        begin
        @model_object.save!
        respond_to do |format|
            format.html { redirect_to send("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.underscore.humanize} was successfully created." }
            format.json { render :show, status: :created, location: @model_object }
        end
        rescue ActiveRecord::RecordInvalid => e
        respond_to do |format|
            format.js { render :create_error}
            format.html { redirect_to send("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_path"), alert: @model_object.errors.full_messages.join(", ") }
        end
        end
    end

    # PATCH/PUT /staffs/1
    # PATCH/PUT /staffs/1.json
    def update    
        begin
        @model_object.update!(model_object_params)
        
        respond_to do |format|
            format.html { redirect_to send("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.underscore.humanize} was successfully updated." }
            format.json { render :show, status: :ok, location: @model_object }
        end
        rescue ActiveRecord::RecordInvalid => e
        respond_to do |format|
            format.js { render :update_error}
            format.html { redirect_to send("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_path"), alert: @model_object.errors.full_messages.join(", ") }
        end
        end
    end

    # DELETE /staffs/1
    # DELETE /staffs/1.json
    def destroy
        begin
            @model_object.destroy! unless @model_object.deleted?
            respond_to do |format|
                flash.now[:notice] = "#{@model_name.underscore.humanize} was successfully Deleted."
                format.js
                format.html { redirect_to send("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.underscore.humanize} was successfully Deleted." }
                format.json { render :show, status: :ok, location: @model_object }
            end
        rescue ActiveRecord::RecordInvalid => e
            respond_to do |format|
                flash.now[:alert] = @model_object.errors.full_messages.join(", ")
                format.js { render :update_error}
                format.html { redirect_to send("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_path"), alert: @model_object.errors.full_messages.join(", ") }
            end
        end
    end  
    
    def restore
        @model_object = @model_name.constantize.only_deleted.find(params[:id])
        @model_object.restore!

        respond_to do |format|
            flash.now[:notice] = "#{@model_name.underscore.humanize} was successfully Restored."
            format.js
            format.html { redirect_to send("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.underscore.humanize} was successfully Restored." }
            format.json { render :show, status: :ok, location: @model_object }
        end
    end

    def really_destroy
        @model_object = @model_name.constantize.only_deleted.find(params[:id])
        @model_object.really_destroy!

        respond_to do |format|
            flash.now[:notice] = "#{@model_name.underscore.humanize} was deleted permanently."
            format.js
            format.html { redirect_to send("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.underscore.humanize} was deleted permanently." }
            format.json { render :show, status: :ok, location: @model_object }
        end
    end  

    def update_balance
        @credit_sum = StaffLedgerBook.where(staff_id: @model_object.id).sum(:credit)
        @debit_sum  = StaffLedgerBook.where(staff_id: @model_object.id).sum(:debit)
        @updated_balance = @credit_sum.to_f - @debit_sum.to_f

        @model_object.update(balance: @updated_balance)

        render json: { updated_balance: @updated_balance }
    end

    # GET /v2/<namespace>/staffs/staff_balance.json?staff_id=1
    def staff_balance
        staff = Staff.find(params[:staff_id])
        respond_to do |format|
            format.json do
                render json: {
                    status: 'success',
                    balance: staff.balance.to_f,
                    credit_limit: staff.credit_limit&.to_f
                }, status: :ok
            end
        end
    end


    private

    def full_year_report
        @current_year = Time.current.year
        staff_id   = @model_object.id

        oldest_year = StaffLedgerBook.minimum(:created_at)&.year || @current_year
        @user_summary = {}

        (oldest_year..@current_year).each do |year|
            range = Date.new(year, 1, 1).beginning_of_day..Date.new(year, 12, 31).end_of_day

            debit  = StaffLedgerBook.where(staff_id: staff_id, created_at: range).sum(:debit).to_f
            credit = StaffLedgerBook.where(staff_id: staff_id, created_at: range).sum(:credit).to_f

            closing = StaffLedgerBook.where(staff_id: staff_id)
                                .where('created_at <= ?', range.end)
                                .order(created_at: :desc)
                                .limit(1)
                                .pick(:balance)
                                .to_f

            @user_summary[year] = {
            staff_id: staff_id,
            debit: debit,
            credit: credit,
            movement: credit - debit,
            closing_balance: closing
            }
        end

        @total_debit   = @user_summary.values.sum { |v| v[:debit] }
        @total_credit  = @user_summary.values.sum { |v| v[:credit] }
        @total_movement = @total_credit - @total_debit

        @opening_balance = StaffLedgerBook.where(staff_id: staff_id)
                                    .where('created_at < ?', Date.new(oldest_year, 1, 1).beginning_of_day)
                                    .order(created_at: :desc)
                                    .limit(1)
                                    .pick(:balance)
                                    .to_f

        @closing_balance = @opening_balance + @total_movement
    end

    def full_month_report
        @current_year = params[:year].presence&.to_i || Time.current.year
        staff_id   = @model_object.id
        @user_summary = {}

        (1..12).each do |month|
            start_date = Date.new(@current_year, month, 1).beginning_of_day
            end_date   = Date.new(@current_year, month, -1).end_of_day
            range = start_date..end_date

            debit  = StaffLedgerBook.where(staff_id: staff_id, created_at: range).sum(:debit).to_f
            credit = StaffLedgerBook.where(staff_id: staff_id, created_at: range).sum(:credit).to_f

            closing = StaffLedgerBook.where(staff_id: staff_id)
                                .where('created_at <= ?', range.end)
                                .order(created_at: :desc)
                                .limit(1)
                                .pick(:balance)
                                .to_f

            @user_summary[month] = {
            staff_id: staff_id,
            month_name: Date::MONTHNAMES[month],
            debit: debit,
            credit: credit,
            movement: credit - debit,
            closing_balance: closing
            }
        end

        @total_debit   = @user_summary.values.sum { |v| v[:debit] }
        @total_credit  = @user_summary.values.sum { |v| v[:credit] }
        @total_movement = @total_credit - @total_debit

        @opening_balance = StaffLedgerBook.where(staff_id: staff_id)
                                    .where('created_at < ?', Date.new(@current_year, 1, 1).beginning_of_day)
                                    .order(created_at: :desc)
                                    .limit(1)
                                    .pick(:balance)
                                    .to_f

        @closing_balance = @opening_balance + @total_movement
    end

    def full_monthly_report
        @current_year  = params[:year].presence&.to_i  || Time.current.year
        @current_month = params[:month].presence&.to_i || Time.current.month
        staff_id    = @model_object.id

        start_of_month = Date.new(@current_year, @current_month, 1)
        end_of_month   = start_of_month.end_of_month
        @user_summary  = {}

        (1..end_of_month.day).each do |day|
            date  = Date.new(@current_year, @current_month, day)
            range = date.beginning_of_day..date.end_of_day

            debit  = StaffLedgerBook.where(staff_id: staff_id, created_at: range).sum(:debit).to_f
            credit = StaffLedgerBook.where(staff_id: staff_id, created_at: range).sum(:credit).to_f

            closing = StaffLedgerBook.where(staff_id: staff_id)
                                .where('created_at <= ?', range.end)
                                .order(created_at: :desc)
                                .limit(1)
                                .pick(:balance)
                                .to_f

            @user_summary[day] = {
            date: date.strftime("%d %b"),
            staff_id: staff_id,
            debit: debit,
            credit: credit,
            movement: credit - debit,
            closing_balance: closing
            }
        end

        @total_debit   = @user_summary.values.sum { |v| v[:debit] }
        @total_credit  = @user_summary.values.sum { |v| v[:credit] }
        @total_movement = @total_credit - @total_debit

        @opening_balance = StaffLedgerBook.where(staff_id: staff_id)
                                    .where('created_at < ?', start_of_month.beginning_of_day)
                                    .order(created_at: :desc)
                                    .limit(1)
                                    .pick(:balance)
                                    .to_f

        @closing_balance = @opening_balance + @total_movement
    end

    def full_day_report
        @current_year  = params[:year].presence&.to_i  || Time.current.year
        @current_month = params[:month].presence&.to_i || Time.current.month
        @current_day   = params[:day].presence&.to_i   || Time.current.day
        staff_id       = @model_object.id

        date  = Date.new(@current_year, @current_month, @current_day)
        range = date.beginning_of_day..date.end_of_day

        # 1) Per-staff totals (debit, credit, movement)
        summary = StaffLedgerBook
            .joins(:staff)
            .where(staff_id: staff_id, created_at: range)
            .group('staffs.id', 'staffs.name')
            .select(
                'staffs.id AS staff_id',
                'staffs.name AS staff_name',
                'COALESCE(SUM(staff_ledger_books.debit), 0) AS debit',
                'COALESCE(SUM(staff_ledger_books.credit), 0) AS credit',
                'COALESCE(SUM(staff_ledger_books.credit), 0) - COALESCE(SUM(staff_ledger_books.debit), 0) AS movement'
            )


        @user_summary = summary.each_with_object({}) do |record, hash|
            hash[record.staff_name] = {
            staff_id: record.staff_id,
            debit: record.debit.to_f,
            credit: record.credit.to_f,
            movement: record.movement.to_f,
            }
        end

        

        # 2) Opening balance (last before this day)
        @opening_balance = StaffLedgerBook
                            .where(staff_id: staff_id)
                            .where('created_at < ?', date.beginning_of_day)
                            .order(created_at: :desc)
                            .limit(1)
                            .pick(:balance)
                            .to_f

        # 3) True closing balance (last ledger entry of the day)
        @closing_balance = StaffLedgerBook
                            .where(staff_id: staff_id)
                            .where('created_at <= ?', date.end_of_day)
                            .order(created_at: :desc)
                            .limit(1)
                            .pick(:balance)
                            .to_f

        # 4) Totals for the day
        totals = StaffLedgerBook
            .where(staff_id: staff_id, created_at: range)
            .select(
                'COALESCE(SUM(debit), 0) AS total_debit',
                'COALESCE(SUM(credit), 0) AS total_credit',
                'COALESCE(SUM(credit), 0) - COALESCE(SUM(debit), 0) AS total_movement'
            )
            .first

        @total_debit   = totals&.total_debit.to_f || 0.0
        @total_credit  = totals&.total_credit.to_f || 0.0
        @total_movement = totals&.total_movement.to_f || 0.0

        # 5) Update per-staff closing balance in the summary
        if @user_summary.present?
            key = @user_summary.keys.first
            @user_summary[key][:movement] = @closing_balance
        end
    end


    def account_sums
        @account_sums = StaffLedgerBook
        .group(:staff_id)
        .select(
            'staff_id,
            COALESCE(SUM(credit), 0) AS total_credit,
            COALESCE(SUM(debit), 0) AS total_debit,
            COALESCE(SUM(credit), 0) - COALESCE(SUM(debit), 0) AS total_balance'
        )
        .index_by(&:staff_id)
    end

    def prepare_staffs_index_pdf_data
        monthly_wage_total = 0.0
        advance_total = 0.0
        short_pay_total = 0.0
        credit_total = 0.0
        debit_total = 0.0
        balance_total = 0.0
        @sorted_data = []

        # Only the ticked staff when the list sent ?ids= (ExportSelection), so
        # the running totals are theirs. Each row carries its id because
        # PdfExportService narrows @sorted_data by it too; without one, a
        # ticked export came out empty.
        ExportSelection.narrow(@q.result, params).includes(:department, :staff_raw_products).find_each do |staff|
          credit = @account_sums[staff.id]&.total_credit.to_f.round(2)
          debit = @account_sums[staff.id]&.total_debit.to_f.round(2)
          monthly_wage = staff.staff_salary_or_wage.to_f.round(2)
          advance = staff.advance_amount.to_f.round(2)
          short_pay = staff.wage_debit.to_f.round(2)
          balance = staff.balance.to_f.round(2)

          monthly_wage_total += monthly_wage
          advance_total += advance
          short_pay_total += short_pay
          credit_total += credit
          debit_total += debit
          balance_total += balance

          @sorted_data << {
            id: staff.id,
            department: "#{staff.department.present? ? staff.department.title : ''}: #{staff.staff_raw_products.present? ? staff.staff_raw_products_titles : ''}",
            code: staff.code,
            name: staff.full_name.presence || "#{staff.name} #{staff.father}".strip,
            monthly_wage: monthly_wage,
            advance: advance,
            short_pay: short_pay,
            credit: credit,
            debit: debit,
            balance: balance,
            monthly_wage_total: monthly_wage_total.round(2),
            advance_total: advance_total.round(2),
            short_pay_total: short_pay_total.round(2),
            credit_total: credit_total.round(2),
            debit_total: debit_total.round(2),
            balance_total: balance_total.round(2)
          }
        end
    end

    def calculate_table_totals(records, sums)
        totals = { credit: 0.0, debit: 0.0, balance: 0.0 }
        return totals if sums.blank?

        Array(records).each do |record|
            sum = sums[record.id]
            next unless sum

            totals[:credit]  += sum.total_credit.to_f
            totals[:debit]   += sum.total_debit.to_f
            totals[:balance] += sum.total_balance.to_f
        end

        totals
    end

    # Use callbacks to share common setup or constraints between actions.
    def set_model_object
        # with_deleted: a repeated DELETE for a row already gone must not 404, or
        # crm_scaffold.js falls back to a real POST and flashes on the next page.
        @model_object = @model_name.constantize.with_deleted.find(params[:id])
    end

    def set_basic_data
        @table_name = 'staffs'
        @object_name = 'staff'
        @model_name = 'Staff'
        @pos_setting = PosSetting.first
        @pos_setting_sys_type = @pos_setting.sys_type.downcase
        @display_name = @pos_setting.display_name
        
    end

    def build_dealer_query
        if @pos_setting.sys_type.eql?('Dealer')
            if params.dig(:q, :staff_type_eq).present?
                @q = Staff.where(deleted: false).ransack(params[:q])
            else
                @q = Staff.where(deleted: false, staff_type: 'active').ransack(params[:q])
            end
        end
        if @q.result.count > 0
             @q.sorts = ['name asc', 'department_id asc'] if @q.sorts.empty?
        end
        if params[:q].present?
            @name = params[:q][:id_eq]
            @department=params[:q][:department_id_in]
        end
        if params[:submit_remove_wege_debit]
            @staffs_pdf = @q.result(distinct: true)
            @staffs_pdf.update_all(wage_debit:0)
        end
    end
    def set_staff_data
        @departments   = Department.all
        @staff_names   = @model_name.constantize.all
        @staffs_total  = @q.result(distinct: true)
        @staffs        = @staffs_total.page(params[:page]).per(50)
        @total         = @staffs_total.pluck('SUM(advance_amount)', 'SUM(balance)', 'SUM(wage_debit)')
        @staffs_pays   = Salary.where(
                            "extract(month from created_at) = ? AND extract(year from created_at) = ? AND staff_id IN (?)",
                            Date.today.month,
                            Date.today.year,
                            @model_name.constantize.pluck(:id)
                            ).where(payment_type: 0)
        @staffs_pdf    = @q.result(distinct: true)
        @staff_count = []
        @staff_count.push(@model_name.constantize.where('balance > 0').count)
        @staff_count.push(@model_name.constantize.where('balance < 0').count)
        @staff_count.push(@model_name.constantize.where('balance = 0').count)
        @total_dep_count = @model_name.constantize.joins(:department).group('departments.title').count
        @dep_title = @total_dep_count.keys.map { |a| a.gsub(' ', '-') }
        @dep_user = @total_dep_count.values

        @balance_sum = []
        @balance_sum.push(@model_name.constantize.where('balance > 0').sum(:balance).to_f)
        @balance_sum.push(@model_name.constantize.where('balance < 0').sum(:balance).to_f)
    end
    # Never trust parameters from the scary internet, only allow the white list through.
    def model_object_params
        params.require(@object_name).permit(:code, :name, :father, :education, :gender, :phone, :address, :cnic, :date_of_joining, :date_of_leaving, :yearly_increment, :credit_limit,
                                  :monthly_salary, :school_branch_id, :wage_rate, :balance, :staff_department, :department_id, :staff_type, :wage_debit,
                                    :raw_product_quantity, :profile_image, :is_agent, :staff_raw_products_attributes => [:id, :staff_id, :raw_product_id, :_destroy],
                                  contact_attributes: [:country_id, :city_id, :address, :home, :office, :Mobile, :fax,
                                    :email, :comment, :status, :permanent_address, :contactable_id, :contactable_type, :date_of_birth])
    end



    def send_email_file
        EmailJob.perform_later(@q.result.as_json, 'staffs/index.pdf.erb', params[:email_value],
                                params[:email_choice], params[:subject], params[:body],
                                current_user, "staffs-Total-#{@q.result.count}-#{DateTime.now.strftime('%d-%m-%Y-%H-%M')}")
        flash[:notice] = if params[:email_value].present?
                            "Email has been sent to #{params[:email_value]}"
                        else
                            "Email has been sent to #{current_user.email}"
                        end
        redirect_to staffs_path
    end

    def set_edit_new_data
        @departments = Department.all
        @cities = City.all
        @countries = Country.all
        @raw_products = RawProduct.all
        @chart_of_accounts = ChartOfAccount.all
    end

    def export_file
        export_data('City')
    end
end