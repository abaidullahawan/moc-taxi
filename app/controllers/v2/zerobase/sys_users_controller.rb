# frozen_string_literal: true

# Cities Controller
class V2::Zerobase::SysUsersController < ApplicationController
    include PdfCsvGeneralMethod
    include V2::Concerns::SysUserAnalytics

    # sys_user_balance is the balance lookup behind the ledger forms, open to
    # anyone who can record an entry, as the v1 one is.
    before_action :check_access, except: %i[sys_user_balance]
    before_action :set_per_page_pagination, only: %i[index payable receiveable customer supplier own]
    before_action :set_basic_data
    before_action :set_model_object, only: %i[show edit update destroy analytics]
    before_action :account_sums, only: %i[index payable receiveable]
    before_action :set_form_data, only: %i[new edit index payable receiveable]


    def index
        base_scope = @model_name.constantize.excluding_core_seeds.where(for_crms: [false, nil])

        @options_for_select = base_scope
        @options_for_archive_select = @model_name.constantize.only_deleted

        # Prepare query with product count using Ransack
        @q = base_scope.ransack(params[:q])
        @deleted = @model_name.constantize.only_deleted.ransack(params[:d], search_key: :d)

        # Default sorting if none provided
        @q.sorts = 'name asc' if @q.sorts.empty? && @q.result.any?
        @deleted.sorts = 'name asc' if @deleted.sorts.empty? && @deleted.result.any?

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

        # === SysUser-specific logic extracted ===
        set_sys_user_stats
        # ========================================

        @deleted_total       = @deleted.result.count
        @model_listing_total = @q.result.count
        @payable_total   = @model_name.constantize.excluding_core_seeds.where("balance > 0").ransack(params[:q]).result.count
        @receivable_total = @model_name.constantize.excluding_core_seeds.where("balance < 0").ransack(params[:q]).result.count
        @coa_sys_users = @model_name.constantize.core_seeded.order(:name)
        @coa_sys_user_totals = calculate_table_totals(@coa_sys_users, @account_sums)


        # Handle downloads and exports
        download_csv_file(table_name: @table_name, method_name: 'index', controller_name: "#{@table_name}_controller") if request[:csv].present?
        download_pdf_file(table_name: @table_name, method_name: sys_users_pdf_export_method('index'), controller_name: "#{@table_name}_controller") if params[:pdf].present?
        send_email_file if params[:email].present?
        export_file if params[:export_data].present?  

        @company_type = super_admin_company_name
        pdf_paths = export_file_paths(:pdf, "#{@table_name}_controller")
        csv_paths = export_file_paths(:csv, "#{@table_name}_controller")

        @all_files = (pdf_paths + csv_paths)
                        .sort_by { |path| File.mtime(path) }
                        .reverse
                        .map { |path| File.basename(path) }
    end

    def show
        @versions = PaperTrail::Version
        .where(item_type: @model_name, item_id: @model_object.id)
        .order(created_at: :desc)
        .limit(20)

        user_ids = @versions.pluck(:whodunnit).uniq.compact
        users = User.where(id: user_ids).pluck(:id, :name)
        @user_list = users.to_h

        @detail_reports = @model_name.constantize.all.where(sys_user_id: @model_object.id)

        @recent_transactions = party_ledger_rows.where(sys_user_id: @model_object.id).order(created_at: :desc).limit(7)

        # Lifetime totals for the Credit / Debit tiles on the detail card
        # (from the user's history limit on, HistoryAccess).
        ledger = party_ledger_rows.where(sys_user_id: @model_object.id)
        @ledger_credit = ledger.sum(:credit).to_f
        @ledger_debit  = ledger.sum(:debit).to_f

        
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
            format.json { render json: sys_user_analytics_payload(params) }
        end
    end

    # The party's balance and the running balance on each of their ledger
    # entries, by the one rule every save uses: opening balance plus credit
    # less debit (LedgerBook.recalculate_running_balances_for_sys_user!). This
    # used to write credit less debit alone, so refreshing a party with an
    # opening balance lost it until their next entry put it back.
    def update_balance
        LedgerBook.recalculate_running_balances_for_sys_user!(@model_object.id)
        @updated_balance = @model_object.reload.balance.to_f

        render json: { updated_balance: @updated_balance }
    end

    # GET sys_users/sys_user_balance?sys_user_id= — the party's balance and
    # credit limit for the ledger forms' balance cards (data-crm-balance). The
    # route always pointed here, but the action was never written, so the card
    # got a 404 and read 0.0. Same answer as the v1 SysUsersController's.
    def sys_user_balance
        sys_user = SysUser.find(params[:sys_user_id])
        respond_to do |format|
            format.json do
                render json: {
                    status: 'success',
                    balance: sys_user.balance.to_f,
                    credit_limit: sys_user.credit_limit&.to_f
                }, status: :ok
            end
        end
    end

    def payable
        @q = @model_name.constantize.where('balance > 0').ransack(params[:q])
        @q.sorts = 'name asc' if @q.result.any? && @q.sorts.empty?

        @payable_total_balance = @q.result.sum(:balance).to_f.round(2)

        @model_listing = @q.result(distinct: true).page(params[:page]).per(@custom_pagination)
        @table_totals = calculate_table_totals(@model_listing, @account_sums)

        @options_for_select_payable = @model_name.constantize.where('balance > 0')
        @user_types = UserType.all
        @reports = Report.where(report_model: @table_name)

        # unified download/export
        download_csv_file(table_name: @table_name, method_name: 'payable', controller_name: "#{@table_name}_controller") if request[:csv].present?
        download_pdf_file(table_name: @table_name, method_name: sys_users_pdf_export_method('payable'), controller_name: "#{@table_name}_controller") if params[:pdf].present?
        # The export redirected back to the page; rendering too raised DoubleRenderError.
        return if performed?

        respond_to do |format|
            format.js 
            format.html
        end
    end

    def receiveable
        @q = @model_name.constantize.where('balance < 0').ransack(params[:q])
        @q.sorts = 'name asc' if @q.result.any? && @q.sorts.empty?

        @receiveable_total_balance = @q.result.sum(:balance).to_f.round(2)

        if params[:q].present?
            @code            = params[:q][:code]
            @cnic            = params[:q][:cnic]
            @name            = params[:q][:name_or_code_cont]
            @user_type       = params[:q][:user_type]
            @user_group      = params[:q][:user_group_eq]
            @contact         = params[:q][:contact]
            @status          = params[:q][:status]
            @occupation      = params[:q][:occupation]
            @credit_status   = params[:q][:credit_status]
            @credit_limit    = params[:q][:credit_limit]
            @opening_balance = params[:q][:opening_balance]
        end
        
        @model_listing = @q.result(distinct: true).page(params[:page]).per(@custom_pagination)
        @table_totals = calculate_table_totals(@model_listing, @account_sums)
        @options_for_select_receiveable = @model_name.constantize.where('balance < 0')
        @user_types = UserType.all
        @reports = Report.where(report_model: @table_name)

        # unified download/export
        download_csv_file(table_name: @table_name, method_name: 'receiveable', controller_name: "#{@table_name}_controller") if request[:csv].present?
        download_pdf_file(table_name: @table_name, method_name: sys_users_pdf_export_method('receiveable'), controller_name: "#{@table_name}_controller") if params[:pdf].present?
        # The export redirected back to the page; rendering too raised DoubleRenderError.
        return if performed?

        respond_to do |format|
            format.js
            format.html
        end
    end

    def customer
        @options_for_select = @model_name.constantize.where(user_group: ['Customer'])
        @q = @options_for_select.ransack(params[:q])
        @q.sorts = 'id asc' if @q.result.any? && @q.sorts.empty?

        @name = params[:q][:name_or_code_cont] if params[:q].present?
        @model_listing = @q.result
        @user_types = UserType.all

        # unified download/export
        download_csv_file(table_name: @table_name, method_name: 'customer', controller_name: "#{@table_name}_controller") if request[:csv].present?
        download_pdf_file(table_name: @table_name, method_name: sys_users_pdf_export_method('customer'), controller_name: "#{@table_name}_controller") if params[:pdf].present?
    end

    def supplier
        check_access_of('sys_users/supplier')
        @options_for_select = @model_name.constantize.where(user_group: ['Supplier'])
        @q = @options_for_select.ransack(params[:q])
        @q.sorts = 'id asc' if @q.result.any? && @q.sorts.empty?

        @name = params[:q][:name_or_code_cont] if params[:q].present?
        @model_listing = @q.result
        @user_types = UserType.all

        # unified download/export
        download_csv_file(table_name: @table_name, method_name: 'supplier', controller_name: "#{@table_name}_controller") if request[:csv].present?
        download_pdf_file(table_name: @table_name, method_name: sys_users_pdf_export_method('supplier'), controller_name: "#{@table_name}_controller") if params[:pdf].present?
    end

    def own
        check_access_of('sys_users/own')
        @options_for_select = @model_name.constantize.where(user_group: ['Own'])
        @q = @options_for_select.ransack(params[:q])
        @q.sorts = 'id asc' if @q.result.any? && @q.sorts.empty?

        @name = params[:q][:name_or_code_cont] if params[:q].present?
        @model_listing = @q.result
        @user_types = UserType.all

        # unified download/export
        download_csv_file(table_name: @table_name, method_name: 'own', controller_name: "#{@table_name}_controller") if request[:csv].present?
        download_pdf_file(table_name: @table_name, method_name: sys_users_pdf_export_method('own'), controller_name: "#{@table_name}_controller") if params[:pdf].present?
    end

    def new
        @model_object = @model_name.constantize.new
        @model_object.notes.build
        @model_object.build_contact
        @model_object.follow_ups.build
    end

    def edit
    end

    def create
        @model_object = @model_name.constantize.new(model_object_params)  
        begin
        @model_object.save!
        respond_to do |format|
            format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.underscore.humanize} was successfully created." }
            format.json { render :show, status: :created, location: @model_object }
        end
        rescue ActiveRecord::RecordInvalid => e
        respond_to do |format|
            format.js { render :create_error}
            format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_path"), alert: @model_object.errors.full_messages.join(", ") }
        end
        end
    end


    def update
        begin
            handle_remark_and_transfer_fee if params[:order_id] && params[:commit]

            @model_object.update!(model_object_params)

            respond_to do |format|
            format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"),
                                        notice: "#{@model_name.underscore.humanize} was successfully updated." }
            format.json { render :show, status: :ok, location: @model_object }
            end
        rescue ActiveRecord::RecordInvalid => e
            respond_to do |format|
            format.js   { render :update_error }
            format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_path"),
                                        alert: @model_object.errors.full_messages.join(", ") }
            end
        end
    end

    def destroy
        begin
            @model_object.destroy! unless @model_object.deleted?
            respond_to do |format|
                flash.now[:notice] = "#{@model_name.underscore.humanize} was successfully Deleted."
                format.js
                format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.underscore.humanize} was successfully Deleted." }
                format.json { render :show, status: :ok, location: @model_object }
            end
        rescue ActiveRecord::RecordInvalid => e
            respond_to do |format|
                flash.now[:alert] = @model_object.errors.full_messages.join(", ")
                format.js { render :update_error}
                format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_path"), alert: @model_object.errors.full_messages.join(", ") }
            end
        end
    end  

    def restore
        @model_object = @model_name.constantize.only_deleted.find(params[:id])
        @model_object.restore!

        respond_to do |format|
            flash.now[:notice] = "#{@model_name.underscore.humanize} was successfully Restored."
            format.js
            format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.underscore.humanize} was successfully Restored." }
            format.json { render :show, status: :ok, location: @model_object }
        end
    end

    def really_destroy
        @model_object = @model_name.constantize.only_deleted.find(params[:id])
        @model_object.really_destroy!

        respond_to do |format|
            flash.now[:notice] = "#{@model_name.underscore.humanize} was deleted permanently."
            format.js
            format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.underscore.humanize} was deleted permanently." }
            format.json { render :show, status: :ok, location: @model_object }
        end
    end

    private

    # The party's ledger entries the user may see: from their history limit
    # on (HistoryAccess). Opening and closing balances are the stored running
    # balances, so they stay right.
    def party_ledger_rows
        within_history_rows(LedgerBook.all)
    end

    def full_year_report
        @current_year = Time.current.year
        sys_user_id   = @model_object.id

        oldest_year = party_ledger_rows.minimum(:created_at)&.year || @current_year
        @user_summary = {}

        (oldest_year..@current_year).each do |year|
            range = Date.new(year, 1, 1).beginning_of_day..Date.new(year, 12, 31).end_of_day

            debit  = party_ledger_rows.where(sys_user_id: sys_user_id, created_at: range).sum(:debit).to_f
            credit = party_ledger_rows.where(sys_user_id: sys_user_id, created_at: range).sum(:credit).to_f

            closing = LedgerBook.where(sys_user_id: sys_user_id)
                                .where('created_at <= ?', range.end)
                                .order(created_at: :desc)
                                .limit(1)
                                .pick(:balance)
                                .to_f

            @user_summary[year] = {
            sys_user_id: sys_user_id,
            debit: debit,
            credit: credit,
            movement: credit - debit,
            closing_balance: closing
            }
        end

        @total_debit   = @user_summary.values.sum { |v| v[:debit] }
        @total_credit  = @user_summary.values.sum { |v| v[:credit] }
        @total_movement = @total_credit - @total_debit

        @opening_balance = LedgerBook.where(sys_user_id: sys_user_id)
                                    .where('created_at < ?', Date.new(oldest_year, 1, 1).beginning_of_day)
                                    .order(created_at: :desc)
                                    .limit(1)
                                    .pick(:balance)
                                    .to_f

        @closing_balance = @opening_balance + @total_movement
    end

    def full_month_report
        @current_year = params[:year].presence&.to_i || Time.current.year
        sys_user_id   = @model_object.id
        @user_summary = {}

        (1..12).each do |month|
            start_date = Date.new(@current_year, month, 1).beginning_of_day
            end_date   = Date.new(@current_year, month, -1).end_of_day
            range = start_date..end_date

            debit  = party_ledger_rows.where(sys_user_id: sys_user_id, created_at: range).sum(:debit).to_f
            credit = party_ledger_rows.where(sys_user_id: sys_user_id, created_at: range).sum(:credit).to_f

            closing = LedgerBook.where(sys_user_id: sys_user_id)
                                .where('created_at <= ?', range.end)
                                .order(created_at: :desc)
                                .limit(1)
                                .pick(:balance)
                                .to_f

            @user_summary[month] = {
            sys_user_id: sys_user_id,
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

        @opening_balance = LedgerBook.where(sys_user_id: sys_user_id)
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
        sys_user_id    = @model_object.id

        start_of_month = Date.new(@current_year, @current_month, 1)
        end_of_month   = start_of_month.end_of_month
        @user_summary  = {}

        (1..end_of_month.day).each do |day|
            date  = Date.new(@current_year, @current_month, day)
            range = date.beginning_of_day..date.end_of_day

            debit  = party_ledger_rows.where(sys_user_id: sys_user_id, created_at: range).sum(:debit).to_f
            credit = party_ledger_rows.where(sys_user_id: sys_user_id, created_at: range).sum(:credit).to_f

            closing = LedgerBook.where(sys_user_id: sys_user_id)
                                .where('created_at <= ?', range.end)
                                .order(created_at: :desc)
                                .limit(1)
                                .pick(:balance)
                                .to_f

            @user_summary[day] = {
            date: date.strftime("%d %b"),
            sys_user_id: sys_user_id,
            debit: debit,
            credit: credit,
            movement: credit - debit,
            closing_balance: closing
            }
        end

        @total_debit   = @user_summary.values.sum { |v| v[:debit] }
        @total_credit  = @user_summary.values.sum { |v| v[:credit] }
        @total_movement = @total_credit - @total_debit

        @opening_balance = LedgerBook.where(sys_user_id: sys_user_id)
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
        sys_user_id    = @model_object.id

        date  = Date.new(@current_year, @current_month, @current_day)
        range = date.beginning_of_day..date.end_of_day

        # 1) Per-user summary: total debit, credit, and movement
        summary = party_ledger_rows
                    .joins(:sys_user)
                    .where(sys_user_id: sys_user_id, created_at: range)
                    .group('sys_users.id', 'sys_users.name')
                    .select(
                        'sys_users.id AS sys_user_id',
                        'sys_users.name AS user_name',
                        'COALESCE(SUM(ledger_books.debit), 0) AS debit',
                        'COALESCE(SUM(ledger_books.credit), 0) AS credit',
                        'COALESCE(SUM(ledger_books.credit), 0) - COALESCE(SUM(ledger_books.debit), 0) AS movement'
                    )

        @user_summary = summary.each_with_object({}) do |record, hash|
            hash[record.user_name] = {
            sys_user_id: record.sys_user_id,
            debit: record.debit.to_f,
            credit: record.credit.to_f,
            movement: record.movement.to_f,
            closing_balance: 0.0
            }
        end

        # 2) Opening balance before the day
        @opening_balance = LedgerBook
                            .where(sys_user_id: sys_user_id)
                            .where('created_at < ?', date.beginning_of_day)
                            .order(created_at: :desc)
                            .limit(1)
                            .pick(:balance)
                            .to_f

        # 3) Closing balance for the day
        @stored_closing_balance = LedgerBook
                                    .where(sys_user_id: sys_user_id)
                                    .where('created_at <= ?', date.end_of_day)
                                    .order(created_at: :desc)
                                    .limit(1)
                                    .pick(:balance)
                                    .to_f

        if @user_summary.present?
            key = @user_summary.keys.first
            @user_summary[key][:closing_balance] = @stored_closing_balance
        end

        # 4) Daily totals
        totals = party_ledger_rows
                    .where(sys_user_id: sys_user_id, created_at: range)
                    .select(
                        'COALESCE(SUM(debit), 0) AS total_debit',
                        'COALESCE(SUM(credit), 0) AS total_credit',
                        'COALESCE(SUM(credit), 0) - COALESCE(SUM(debit), 0) AS total_movement'
                    )
                    .first

        @total_debit   = totals&.total_debit.to_f || 0.0
        @total_credit  = totals&.total_credit.to_f || 0.0
        @total_movement = totals&.total_movement.to_f || 0.0

        # 5) Final closing balance = opening + movement
        @closing_balance = @opening_balance + @total_movement
    end

    def set_form_data
        @user_types  = UserType.all
        @cities      = City.all
        @countries   = Country.all
        @staff       = Staff.all
        @user_groups = UserGroup.all
    end

    def account_sums
        @account_sums = LedgerBook
        .group(:sys_user_id)
        .select(
            'sys_user_id,
            COALESCE(SUM(credit), 0) AS total_credit,
            COALESCE(SUM(debit), 0) AS total_debit,
            COALESCE(SUM(credit), 0) - COALESCE(SUM(debit), 0) AS total_balance'
        )
        .index_by(&:sys_user_id)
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
        @model_object =
            if params[:id].present?
            # with_deleted: acts_as_paranoid hides soft-deleted rows, so re-issuing a
            # DELETE for a row that is already gone raised RecordNotFound -> 404 ->
            # crm_scaffold.js fell back to a real form POST, whose html redirect stored
            # a session flash that then appeared on the next page load.
            @model_name.constantize.with_deleted.find(params[:id])
            else
            @model_name.constantize.new
            end

        # always make sure nested contact exists
        @model_object.build_contact if @model_object.respond_to?(:contact) && @model_object.contact.nil?
    end


    def set_basic_data
        @table_name = 'sys_users'
        @object_name = 'sys_user'
        @model_name = 'SysUser'
        @pos_setting = PosSetting.first
        @pos_setting_sys_type = @pos_setting.sys_type.downcase
        @display_name = @pos_setting.display_name
        @all_user = SysUser.where(for_crms: [false, nil])
    end

    # The booking transfer (pos/orders transfer page): this record is the
    # holder the booking moves from, the posted name the one it moves to.
    def handle_remark_and_transfer_fee
        @sys_user = @model_object
        sys_user_name = @sys_user.father.present? ?
                            "#{@sys_user.name} #{@sys_user.suffix} #{@sys_user.father}" :
                            @sys_user.name

        order  = OrderHeader.find_order(params[:order_id], params[:order_type])
        remark = order.remarks.new(
            body:        model_object_params[:name],
            message:     "#{current_user.name} - #{current_user.user_name}",
            from_cnic:   @sys_user.cnic,
            from_phone:  @sys_user.contact&.mobile,
            comment:     sys_user_name,
            remark_type: 'Transfer'
        )

        remark.profile_image.attach(@sys_user.profile_image&.blob)

        handle_transfer_fee(order) if params[:transfer_fee].present? && params[:selected_account].present?

        remark.save!
    end

    def handle_transfer_fee(order)
        order.book_transfer_fee!(fee: params[:transfer_fee], account_id: params[:selected_account], sys_user: @sys_user,
                                 user_name: current_user.user_name)
        PaymentBalanceJob.set(wait: 1.minutes).perform_later(current_user.superAdmin.company_type)
    end

    def set_sys_user_stats
        @sys_user_balance = @q.result.sum(:balance).to_f.round(2)
        @user_types = UserType.all

        @count_sys_user = SysUser.group(:user_group).count
        @count_status   = SysUser.group(:status).count

        @user_count = [
            SysUser.where('balance > 0').count,
            SysUser.where('balance < 0').count,
            SysUser.where('balance = 0').count
        ]

        @user_group_title = @count_sys_user.keys
        @user_group_count = @count_sys_user.values
        @status_title     = @count_status.keys
        @status_count     = @count_status.values

        @total_cities_count = Contact.joins(:city).group('cities.title').count
        @city_title = @total_cities_count.keys.map { |a| a.gsub(' ', '-') }
        @city_user  = @total_cities_count.values

        @balance_sum = [
            SysUser.where('balance > 0').sum(:balance).to_f,
            SysUser.where('balance < 0').sum(:balance).to_f
        ]
    end

    # Never trust parameters from the scary internet, only allow the white list through.
    def model_object_params
        params.require(:sys_user).permit(
            :code,
            :cnic,
            :name,
            :user_type_id,
            :user_group,
            :status,
            :occupation,
            :credit_status,
            :credit_limit,
            :opening_balance,
            :profile_image,
            :balance,
            :gst,
            :ntn,
            :father,
            :nom_name,
            :nom_father,
            :nom_cnic,
            :nom_relation,
            :for_crms,
            :suffix,
            :nom_image,
            contact_attributes: %i[
              id
              address
              home
              office
              mobile
              fax
              email
              comment
              status
              city_id
              country_id
              sys_user_id
              permanent_address
              contactable_type
              contactable_id
              date_of_birth
            ],
            notes_attributes: %i[
              id
              message
              assigned_to_id
              created_by
              notable_id
              notable_type
            ],
            follow_ups_attributes: %i[
              id
              reminder_type
              task_type
              priority
              assigned_to_id
              created_by
              date
              comment
              followable_id
              followable_type
            ],
            cms_data: {}
        )
    end

    # def send_email_file
    #     EmailJob.perform_later(@q.result.as_json, 'cities/index.pdf.erb', params[:email_value],
    #                             params[:email_choice], params[:subject], params[:body],
    #                             current_user, "Cities-Total-#{@q.result.count}-#{DateTime.now.strftime('%d-%m-%Y-%H-%M')}")
    #     flash[:notice] = if params[:email_value].present?
    #                         "Email has been sent to #{params[:email_value]}"
    #                     else
    #                         "Email has been sent to #{current_user.email}"
    #                     end
    #     redirect_to cities_path
    # end

    def export_file
        export_data("#{@model_name}")
    end

    # Row-menu ?pdf=show (and POS/taxi-style single-user export) uses the show
    # template; list/report exports keep each action's template (index, payable, …).
    def sys_users_pdf_export_method(list_method)
        params[:pdf].to_s == 'show' ? 'show' : list_method
    end
end