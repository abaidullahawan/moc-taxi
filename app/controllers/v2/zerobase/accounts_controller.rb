# frozen_string_literal: true

# Cities Controller
class V2::Zerobase::AccountsController < ApplicationController
    include PdfCsvGeneralMethod
    include V2::Pos::AccountsHelper
    include V2::Concerns::AccountAnalytics

    before_action :check_access
    before_action :set_per_page_pagination, only: %i[index]
    before_action :set_basic_data
    before_action :set_model_object, only: %i[show edit update destroy update_balance analytics]
    before_action :set_form_data, only: %i[index new edit]

    
    require 'tempfile'
    require 'csv'

    def index
        base_scope = @model_name.constantize.excluding_core_seeds.order('id asc')

        if @account_ids.present?
            base_scope = base_scope.where(id: @account_ids)
        end

        @options_for_select = base_scope
        @options_for_archive_select = @model_name.constantize.only_deleted
        @options_for_account_type_select = AccountType.all

        @q = base_scope.ransack(params[:q])

        @deleted = @model_name.constantize.only_deleted
            .ransack(params[:d], search_key: :d)
        # Default sorting if none provided
        @q.sorts = 'id asc' if @q.sorts.empty? && @q.result.any?
        @deleted.sorts = 'id asc' if @deleted.sorts.empty? && @deleted.result.any?

        # Paginated item types result
        @model_listing = @q.result.page(params[:page]).per(@custom_pagination)
        @deleted_data = @deleted.result.page(params[:page]).per(@custom_pagination)

        @account_sums = Payment
            .group(:account_id)
            .select(
                'account_id,
                COALESCE(SUM(credit), 0) AS total_credit,
                COALESCE(SUM(debit), 0) AS total_debit,
                COALESCE(SUM(credit), 0) - COALESCE(SUM(debit), 0) AS total_balance'
            )
            .index_by(&:account_id)

        @table_totals = calculate_table_totals(@model_listing, @account_sums)
        # The archived tab lists the same columns and so gets the same footer;
        # without this it was the one listing tab with no totals row.
        @deleted_totals = calculate_table_totals(@deleted_data, @account_sums)
        # With the Sale and Purchase accounts every voucher's bill is booked to,
        # which the main tab leaves out (Account::BILL_ACCOUNTS).
        @coa_accounts = @model_name.constantize.unscope(where: :id)
            .where(id: Account.core_seed_ids + Account::BILL_ACCOUNT_IDS).order('id asc')
        @coa_table_totals = calculate_table_totals(@coa_accounts, @account_sums)


        # Fetch templates for CSV and PDF
        @csv_templates = CsvTemplate.where(table_name: @table_name)
        @pdf_templates = PdfTemplate.where(table_name: @table_name)

        @reports = Report.where(report_model: @table_name)

        @deleted_total=@deleted.result.count
        @model_listing_total=@q.result.count

        # Handle downloads and exports
        download_csv_file(table_name: @table_name, method_name: 'index', controller_name: "#{@table_name}_controller") if request[:csv].present?
        download_pdf_file(table_name: @table_name, method_name: 'index', controller_name: "#{@table_name}_controller") if params[:pdf].present?
        # send_email_file if params[:email].present?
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

        # From the user's history limit on (HistoryAccess).
        @recent_transactions = account_payment_rows.where(account_id: @model_object.id).order(created_at: :desc).limit(7)

        # Credit/debit totals for THIS account. The detail panel shows the same
        # three figures the listing does, and @account_sums is only built in
        # #index — without this the tiles rendered 0.00 while the summary table
        # below them showed the real totals. Scoped to one account, so it is a
        # single grouped row rather than the whole-table query index runs.
        @account_sums = account_payment_rows
            .where(account_id: @model_object.id)
            .group(:account_id)
            .select(
                'account_id,
                COALESCE(SUM(credit), 0) AS total_credit,
                COALESCE(SUM(debit), 0) AS total_debit,
                COALESCE(SUM(credit), 0) - COALESCE(SUM(debit), 0) AS total_balance'
            )
            .index_by(&:account_id)

        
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
            format.json { render json: account_analytics_payload(params) }
        end
    end

    def new
         @model_object = @model_name.constantize.new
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
        @model_object.update!(model_object_params)
        
        respond_to do |format|
            format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.underscore.humanize} was successfully updated." }
            format.json { render :show, status: :ok, location: @model_object }
        end
        rescue ActiveRecord::RecordInvalid => e
        respond_to do |format|
            format.js { render :update_error}
            format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_path"), alert: @model_object.errors.full_messages.join(", ") }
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

    # The account's balance and the running balance on each of its payments.
    def update_balance
        @model_object.recalculate_running_balances!
        @updated_balance = @model_object.reload.amount.to_f
        render json: { updated_balance: @updated_balance }
    end

    private

    # The account's payments the user may see: from their history limit on
    # (HistoryAccess). Opening and closing balances are the stored running
    # balances (amount), so they stay right.
    def account_payment_rows
        within_history_rows(Payment.all)
    end

    def full_year_report
        @current_year = Time.current.year
        account_id    = @model_object.id

        oldest_year = account_payment_rows.minimum(:created_at)&.year || @current_year
        @user_summary = {}

        (oldest_year..@current_year).each do |year|
            range = Date.new(year, 1, 1).beginning_of_day..Date.new(year, 12, 31).end_of_day

            debit  = account_payment_rows.where(account_id: account_id, created_at: range).sum(:debit).to_f
            credit = account_payment_rows.where(account_id: account_id, created_at: range).sum(:credit).to_f

            # Last stored amount of the year (closing balance)
            closing = Payment.where(account_id: account_id)
                            .where('created_at <= ?', range.end)
                            .order(created_at: :desc)
                            .limit(1)
                            .pick(:amount)
                            .to_f

            @user_summary[year] = {
            account_id: account_id,
            debit: debit,
            credit: credit,
            movement: credit - debit,
            closing_balance: closing
            }
        end

        # Totals for all years combined
        @total_debit   = @user_summary.values.sum { |v| v[:debit] }
        @total_credit  = @user_summary.values.sum { |v| v[:credit] }
        @total_movement = @total_credit - @total_debit

        # Opening and closing
        @opening_balance = Payment.where(account_id: account_id)
                                    .where('created_at < ?', Date.new(oldest_year, 1, 1).beginning_of_day)
                                    .order(created_at: :desc)
                                    .limit(1)
                                    .pick(:amount)
                                    .to_f

        @closing_balance = @opening_balance + @total_movement
    end

    def full_month_report
        @current_year = params[:year].presence&.to_i || Time.current.year
        account_id    = @model_object.id
        @user_summary = {}

        (1..12).each do |month|
            start_date = Date.new(@current_year, month, 1).beginning_of_day
            end_date   = Date.new(@current_year, month, -1).end_of_day
            range = start_date..end_date

            debit  = account_payment_rows.where(account_id: account_id, created_at: range).sum(:debit).to_f
            credit = account_payment_rows.where(account_id: account_id, created_at: range).sum(:credit).to_f

            closing = Payment.where(account_id: account_id)
                            .where('created_at <= ?', range.end)
                            .order(created_at: :desc)
                            .limit(1)
                            .pick(:amount)
                            .to_f

            @user_summary[month] = {
            account_id: account_id,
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

        @opening_balance = Payment.where(account_id: account_id)
                                    .where('created_at < ?', Date.new(@current_year, 1, 1).beginning_of_day)
                                    .order(created_at: :desc)
                                    .limit(1)
                                    .pick(:amount)
                                    .to_f

        @closing_balance = @opening_balance + @total_movement
    end

    def full_monthly_report
        @current_year  = params[:year].presence&.to_i  || Time.current.year
        @current_month = params[:month].presence&.to_i || Time.current.month
        account_id     = @model_object.id

        start_of_month = Date.new(@current_year, @current_month, 1)
        end_of_month   = start_of_month.end_of_month
        @user_summary  = {}

        (1..end_of_month.day).each do |day|
            date  = Date.new(@current_year, @current_month, day)
            range = date.beginning_of_day..date.end_of_day

            debit  = account_payment_rows.where(account_id: account_id, created_at: range).sum(:debit).to_f
            credit = account_payment_rows.where(account_id: account_id, created_at: range).sum(:credit).to_f

            closing = Payment.where(account_id: account_id)
                            .where('created_at <= ?', range.end)
                            .order(created_at: :desc)
                            .limit(1)
                            .pick(:amount)
                            .to_f

            @user_summary[day] = {
            date: date.strftime("%d %b"),
            account_id: account_id,
            debit: debit,
            credit: credit,
            movement: credit - debit,
            closing_balance: closing
            }
        end

        @total_debit   = @user_summary.values.sum { |v| v[:debit] }
        @total_credit  = @user_summary.values.sum { |v| v[:credit] }
        @total_movement = @total_credit - @total_debit

        @opening_balance = Payment.where(account_id: account_id)
                                    .where('created_at < ?', start_of_month.beginning_of_day)
                                    .order(created_at: :desc)
                                    .limit(1)
                                    .pick(:amount)
                                    .to_f

        @closing_balance = @opening_balance + @total_movement
    end

    def full_day_report
        @current_year  = params[:year].presence&.to_i  || Time.current.year
        @current_month = params[:month].presence&.to_i || Time.current.month
        @current_day   = params[:day].presence&.to_i   || Time.current.day
        account_id     = @model_object.id

        date  = Date.new(@current_year, @current_month, @current_day)
        range = date.beginning_of_day..date.end_of_day

        # 1) Per-account movement: SUM(debit), SUM(credit), net movement
        summary = account_payment_rows
            .joins(:account)
            .where(account_id: account_id, created_at: range)
            .group('accounts.id', 'accounts.title')
            .select(
            'accounts.id AS account_id',
            'accounts.title AS account_title',
            'COALESCE(SUM(payments.debit), 0) AS debit',
            'COALESCE(SUM(payments.credit), 0) AS credit',
            'COALESCE(SUM(payments.credit), 0) - COALESCE(SUM(payments.debit), 0) AS movement'
            )

        # Build @user_summary with both movement and (stored) closing balance placeholder
        @user_summary = summary.each_with_object({}) do |record, hash|
            hash[record.account_title] = {
            account_id: record.account_id,
            debit: record.debit.to_f,
            credit: record.credit.to_f,
            movement: record.movement.to_f,
            closing_balance: 0.0 # we'll set this below
            }
        end

        # 2) Opening balance: last stored amount BEFORE this day begins
        @opening_balance = Payment
            .where(account_id: account_id)
            .where('created_at < ?', date.beginning_of_day)
            .order(created_at: :desc)
            .limit(1)
            .pick(:amount)
            .to_f

        # 3) Closing stored balance: last stored amount <= end_of_day (if your payments.amount stores running balance)
        @stored_closing_balance = Payment
            .where(account_id: account_id)
            .where('created_at <= ?', date.end_of_day)
            .order(created_at: :desc)
            .limit(1)
            .pick(:amount)

        @stored_closing_balance = @stored_closing_balance.to_f

        # If you want to populate per-account closing_balance in the summary (single account here)
        if @user_summary.present?
            # there's only one key since account_id is specific; assign stored closing to it
            key = @user_summary.keys.first
            @user_summary[key][:closing_balance] = @stored_closing_balance
        end

        # 4) Totals for the day (movement)
        totals = account_payment_rows
            .where(account_id: account_id, created_at: range)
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

    def set_basic_data
        @table_name = 'accounts'
        @object_name = 'account'
        @model_name = 'Account'
    end

    def set_form_data
        created_by_ids = current_user.created_by_ids_list_to_view
        roles_mask = current_user.allowed_to_view_roles_mask_for
        @users = User.where(roles_mask: roles_mask).where('company_type=? or created_by_id=?',current_user.company_type,created_by_ids)
        @account_types = AccountType.all
        @chart_of_accounts = ChartOfAccount.pluck(:id, :title, :code)    
    end
    # Use callbacks to share common setup or constraints between actions.
    def set_model_object
        # with_deleted: acts_as_paranoid hides soft-deleted rows, so re-issuing a
        # DELETE for a row that is already gone raised RecordNotFound -> 404 ->
        # crm_scaffold.js fell back to a real form POST, whose html redirect stored a
        # session flash that then appeared on the next page load.
        scope = @model_name.constantize.with_deleted
        # The Sale and Purchase accounts (Account::BILL_ACCOUNTS) can be read --
        # their statement -- but not edited or deleted.
        scope = scope.unscope(where: :id) if %w[show update_balance analytics].include?(action_name)
        @model_object = scope.find(params[:id])
    end

    # Never trust parameters from the scary internet, only allow the white list through.
    def model_object_params
        params.require(@object_name).permit(:title, :bank_name, :iban_number, :amount, :chart_of_account_id,
                                    :user_id, :default_account, :code, :profile_image, :account_type_id)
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
end