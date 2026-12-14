# frozen_string_literal: true

# Cities Controller
class V2::Zerobase::KeeprAccountsController < ApplicationController
    include PdfCsvGeneralMethod

    before_action :check_access
    before_action :set_per_page_pagination, only: %i[index]
    before_action :set_basic_data
    before_action :set_model_object, only: %i[show edit update destroy]

    require 'tempfile'
    require 'csv'
    # GET /keepr_accounts
    # GET /keepr_accounts.json
    def index
        
        @options_for_select = @model_name.constantize.all
        # The shared settings index renders an Archived pane from this; without it
        # _crm_filter_bar calls .map on nil and the page 500s.
        @options_for_archive_select = @model_name.constantize.only_deleted

        # Prepare query with product count using Ransack
        @q = @model_name.constantize
            .ransack(params[:q])
        @deleted = @model_name.constantize.only_deleted
            .ransack(params[:q])
        # Default sorting if none provided
        @q.sorts = 'id asc' if @q.sorts.empty? && @q.result.any?
        @deleted.sorts = 'id asc' if @deleted.sorts.empty? && @deleted.result.any?

        # Paginated item types result
        @model_listing = @q.result.page(params[:page]).per(@custom_pagination)
        @deleted_data = @deleted.result.page(params[:page]).per(@custom_pagination)

        @model_listing_with_children = @model_listing.arrange(order: :code)

        # Fetch templates for CSV and PDF
        @csv_templates = CsvTemplate.where(table_name: @table_name)
        @pdf_templates = PdfTemplate.where(table_name: @table_name)

        @reports = Report.where(report_model: @table_name)

        @deleted_total=@deleted.result.count
        @model_listing_total=@q.result.count

        # Handle downloads and exports
        download_csv_file(table_name: @table_name, method_name: 'index', controller_name: 'keepr_accounts_controller') if request[:csv].present?
        download_pdf_file(table_name: @table_name, method_name: 'index', controller_name: 'keepr_accounts_controller') if params[:pdf].present?
        send_email_file if params[:email].present?
        export_file if params[:export_data].present?  
        @company_type = super_admin_company_name
        pdf_paths = export_file_paths(:pdf, 'keepr_accounts_controller')
        csv_paths = export_file_paths(:csv, 'keepr_accounts_controller')

        @all_files = (pdf_paths + csv_paths)
        .sort_by { |path| File.mtime(path) }
        .reverse
        .map { |path| File.basename(path) }

    end



    # GET /keepr_accounts/1
    # GET /keepr_accounts/1.json
    # GET /keepr_accounts/1
    def show
        @versions = PaperTrail::Version
            .where(item_type: @model_name, item_id: @model_object.id)
            .order(created_at: :desc)
            .limit(20)

        user_ids = @versions.pluck(:whodunnit).uniq.compact
        users = User.where(id: user_ids).pluck(:id, :name)
        @user_list = users.to_h
    end

    # GET /keepr_accounts/new
    def new
        @model_object = @model_name.constantize.new
    end

    # GET /keepr_accounts/1/edit
    def edit
        
    end

    # POST /keepr_accounts
    # POST /keepr_accounts.json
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

    # PATCH/PUT /keepr_accounts/1
    # PATCH/PUT /keepr_accounts/1.json
    def update    
        begin
        parent_id = nil
        parent_id = params[:keepr_account][:parent_id] if params[:keepr_account][:parent_id].present?
        object = Keepr::Account.find(params[:id])
        object.parent_id = parent_id
        object.update!(model_object_params)
        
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

    # DELETE /keepr_accounts/1
    # DELETE /keepr_accounts/1.json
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

    def analytics
        @reports = Report.where(report_model: @table_name)
        @type = params[:type] || 'all_time'
        case @type
        when 'weekly'
        date_limit = DateTime.current.all_week
        when 'monthly'
        date_limit = DateTime.current.all_month
        when 'yearly'
        date_limit = DateTime.current.all_year
        when 'all_time'
        date_limit = 100.years.ago.beginning_of_year..DateTime.current.end_of_year
        else
        date_limit = DateTime.current.all_day
        end


        if params[:q].present?
        params[:q][:created_at_gteq] = params[:q][:created_at_gteq].to_date.beginning_of_day if params[:q][:created_at_gteq].present?
        params[:q][:created_at_lteq] = params[:q][:created_at_lteq].to_date.end_of_day if params[:q][:created_at_lteq].present?
        @q = @model_name.constantize.ransack(params[:q])
        else
        @q = @model_name.constantize.where(created_at: date_limit).ransack(params[:q])
        end

        @tab = params[:title].present?

        @model_details = @model_name.constantize
                    .left_outer_joins(:contacts)
                    .group(:title)
                    .count


        
        respond_to do |format|
        format.js
        format.html
        end
    end

    # GET .../keepr_accounts/trial_balance_keepr
    #
    # The Trial Balance report. Rebuilt on V2::Accounting::TrialBalance, which
    # derives every figure from the Keepr postings on each request.
    #
    # What the previous implementation got wrong, all of it visible on screen:
    #
    #   * it summed `amount` through Keepr::Posting's scopes but rendered the
    #     result without negating credits, so the Credit column printed
    #     negative numbers and the two totals could not be compared;
    #   * it never computed an opening balance, so a period that started after
    #     the first journal reported each account's movement as its balance;
    #   * it wrote @end_date into BOTH ends of the Ransack range
    #     (`query[:created_at_gteq] = @end_date`), collapsing every search to a
    #     single day;
    #   * it ransacked KeeprAccount on `created_at_*` — the account's own
    #     creation timestamp — while a trial balance filters on the JOURNAL
    #     date. The two are unrelated, so the date filter never selected the
    #     transactions it claimed to.
    #
    # Dates arrive as plain from_date / to_date params rather than through
    # Ransack, because none of this filters the account record itself.
    def trial_balance_keepr
        @start_date, @end_date, @date_error = parse_trial_balance_dates

        @tb_kind         = params[:kind].presence
        @tb_query        = params[:account_query].presence
        @tb_include_zero = params[:include_zero].to_s == '1'

        # An invalid range is reported rather than silently corrected, and no
        # report is generated from it — a trial balance built on dates the user
        # did not choose is worse than none.
        unless @date_error
            @trial_balance = V2::Accounting::TrialBalance.call(
                from_date: @start_date,
                to_date: @end_date,
                include_zero: @tb_include_zero,
                kind: @tb_kind,
                query: @tb_query
            )
        end

        @account_kinds = V2::Accounting::TrialBalance::KIND_LABELS
        @company_name  = super_admin_company_name

        respond_to do |format|
            format.html
            format.csv { send_trial_balance_csv if @trial_balance }
        end
    end

    # GET .../keepr_accounts/trial_balance_account?account_id=
    #
    # The drill-down: every posting behind one line of the report, with a
    # running balance that starts at that account's opening balance so the last
    # row equals the closing balance the report printed.
    #
    # Rendered into the report page over AJAX (format.js), so the user keeps
    # the trial balance they were reading rather than navigating away from it.
    def trial_balance_account
        @start_date, @end_date, @date_error = parse_trial_balance_dates
        @account = KeeprAccount.find_by(id: params[:account_id])

        if @account.nil?
            @ledger_error = 'That account no longer exists.'
        elsif @date_error
            @ledger_error = @date_error
        else
            @ledger = V2::Accounting::AccountLedger.call(
                account: @account, from_date: @start_date, to_date: @end_date
            )
        end

        respond_to do |format|
            format.js
            format.html { redirect_to trial_balance_path_for_current_tenant }
        end
    end

    # GET .../keepr_accounts/trial_balance_print
    #
    # The printable report: same service, same figures, its own bare layout so
    # the browser's print dialog gets a clean sheet rather than the sidebar and
    # the app chrome. Doubles as the "export to PDF" route — the browser's own
    # Save as PDF is what this project's other print views rely on.
    def trial_balance_print
        @start_date, @end_date, @date_error = parse_trial_balance_dates
        @tb_include_zero = params[:include_zero].to_s == '1'

        if @date_error
            redirect_to(trial_balance_path_for_current_tenant, alert: @date_error) and return
        end

        @trial_balance = V2::Accounting::TrialBalance.call(
            from_date: @start_date, to_date: @end_date,
            include_zero: @tb_include_zero,
            kind: params[:kind].presence, query: params[:account_query].presence
        )
        @company_name = super_admin_company_name

        render layout: 'trial_balance_print'
    end

    # The three statements below shared two bugs, both fixed here and in
    # KeeprAccount:
    #
    #   * they filtered on `kind: :REVENUE` / :EXPENSE / :ASSET / … in
    #     UPPERCASE, but KeeprAccount.kinds is lowercase, so EVERY query
    #     matched zero accounts and all three reports rendered nothing but
    #     zero totals. The P&L was reporting no revenue against real books
    #     carrying 174,500.
    #
    #   * the balance helpers computed debit-minus-credit over a signed
    #     `amount` column, which double-counts (see the sign note in
    #     KeeprAccount). They now read the natural balance for the account's
    #     kind, so a statement prints revenue and liabilities as positive
    #     figures without the view negating anything.
    def profit_and_loss_keepr
        @company_name = super_admin_company_name
        @from_date, @to_date, @date_error = statement_dates(
          default_from: Date.current.beginning_of_year,
          default_to:   Date.current.end_of_year
        )

        @revenues = kind_rows(:revenue, from_date: @from_date, to_date: @to_date)
        @expenses = kind_rows(:expense, from_date: @from_date, to_date: @to_date)

        @total_revenue = @revenues.sum { |r| r[:balance] }
        @total_expense = @expenses.sum { |e| e[:balance] }
        @net_profit    = @total_revenue - @total_expense
    end

    def balance_sheet_keepr
        @company_name = super_admin_company_name
        _from, @to_date, @date_error = statement_dates(
          default_from: nil, default_to: Date.current, to_only: true
        )

        @assets      = kind_rows(:asset,     to_date: @to_date)
        @liabilities = kind_rows(:liability, to_date: @to_date)
        @equity      = kind_rows(:equity,    to_date: @to_date)

        @total_assets      = @assets.sum { |a| a[:balance] }
        @total_liabilities = @liabilities.sum { |l| l[:balance] }
        @total_equity      = @equity.sum { |e| e[:balance] }

        # Profit for the period is earned but not yet closed into equity, so a
        # balance sheet built from the ledger alone will NOT balance without
        # it: assets 165,300 against liabilities 74,200 looks like a 91,100
        # hole, which is exactly the retained profit. Carried as its own line
        # so the statement can show why the two sides agree.
        year_from = @to_date.beginning_of_year
        revenue = kind_rows(:revenue, from_date: year_from, to_date: @to_date).sum { |r| r[:balance] }
        expense = kind_rows(:expense, from_date: year_from, to_date: @to_date).sum { |r| r[:balance] }
        @retained_profit = revenue - expense

        @total_liabilities_equity = @total_liabilities + @total_equity + @retained_profit
        @balance_difference = @total_assets - @total_liabilities_equity
        @balanced = @balance_difference.abs < 0.01
    end

    def cash_flow_keepr
        @company_name = super_admin_company_name
        @from_date, @to_date, @date_error = statement_dates(
          default_from: Date.current.beginning_of_year,
          default_to:   Date.current.end_of_year
        )

        # Cash/bank accounts are tagged in extra_settings.cash_flow rather than
        # inferred from the tree, so an installation chooses which accounts
        # count as cash.
        @cash_flows = KeeprAccount.cash_flow_type("cash").map do |acc|
          inflow  = acc.inflow(from_date: @from_date, to_date: @to_date)
          outflow = acc.outflow(from_date: @from_date, to_date: @to_date)
          {
            account: acc,
            inflow: inflow,
            outflow: outflow,
            net: inflow - outflow,
            closing: acc.natural_balance(to_date: @to_date)
          }
        end

        @total_inflow  = @cash_flows.sum { |c| c[:inflow] }
        @total_outflow = @cash_flows.sum { |c| c[:outflow] }
        @net_cash_flow = @total_inflow - @total_outflow
    end
    private

    # Dates for the three trial balance actions, parsed once and validated.
    #
    # Returns [from, to, error]. `error` is a user-facing sentence or nil; the
    # actions above refuse to build a report when it is set rather than
    # quietly substituting a range the user did not ask for.
    #
    # A blank from_date is legitimate and NOT an error: it means "from the
    # beginning of the ledger", and TrialBalance then carries no opening
    # balance. Only a malformed or backwards range is rejected.
    def parse_trial_balance_dates
        from = parse_report_date(params[:from_date])
        to   = parse_report_date(params[:to_date])

        # Default window: the current month, matching the other Keepr reports.
        if params[:from_date].blank? && params[:to_date].blank?
            return [Date.current.beginning_of_month, Date.current.end_of_month, nil]
        end

        # An unparseable date must never leave this method: the views call
        # strftime on whatever comes back (to repopulate the date inputs), and
        # the :invalid sentinel raised NoMethodError there. The error is
        # reported and the field falls back to the month default, so the form
        # still renders and the user can correct it.
        if from == :invalid || to == :invalid
            return [Date.current.beginning_of_month, Date.current.end_of_month,
                    'Enter the dates as YYYY-MM-DD.']
        end

        to ||= Date.current
        if from.present? && from > to
            return [from, to, 'The start date is after the end date — swap them and generate again.']
        end

        [from, to, nil]
    end

    # nil for blank, :invalid for unparseable, a Date otherwise. Distinguishing
    # the two matters: blank is a valid "since the beginning" request, while
    # garbage must be reported instead of silently becoming today.
    def parse_report_date(value)
        return nil if value.blank?

        Date.parse(value.to_s)
    rescue ArgumentError, TypeError
        :invalid
    end

    # The report's own URL for the tenant currently being served. The route
    # helpers are generated per system type (v2_pos_..., v2_zerobase_...), the
    # same interpolation the views in this module already use.
    def trial_balance_path_for_current_tenant
        v2_route("trial_balance_keepr_v2_#{@pos_setting_sys_type_downcase}_keepr_accounts_path")
    end

    # CSV export of exactly what the report shows — same rows, same filters,
    # same order — plus the header block the printed report carries, so a
    # downloaded file identifies itself.
    def send_trial_balance_csv
        tb = @trial_balance
        csv = CSV.generate(headers: false) do |out|
            out << [@company_name.to_s]
            out << ['Trial Balance']
            out << ["Period: #{format_report_date(tb.from_date)} to #{format_report_date(tb.to_date)}"]
            out << ["Generated: #{Time.current.strftime('%d %b %Y %H:%M')}"]
            out << []
            out << ['Account Code', 'Account Name', 'Account Type', 'Debit', 'Credit']
            tb.rows.each do |row|
                out << [row.code, row.name, row.kind_label,
                        format('%.2f', row.debit), format('%.2f', row.credit)]
            end
            out << []
            out << ['', '', 'Total', format('%.2f', tb.total_debit), format('%.2f', tb.total_credit)]
            out << ['', '', 'Difference', format('%.2f', tb.difference), '']
            out << ['', '', 'Status', tb.balanced? ? 'Balanced' : 'Not Balanced', '']
        end

        send_data csv,
                  type: 'text/csv; charset=utf-8; header=present',
                  disposition: "attachment; filename=trial_balance_#{tb.to_date}.csv"
    end

    def format_report_date(date)
        date.present? ? date.strftime('%d %b %Y') : 'Beginning of ledger'
    end
    helper_method :format_report_date

    def account_balances(kind, to_date)
        KeeprAccount.where(kind: kind).map do |acc|
            {
            account: acc,
            balance: acc.balance_upto(to_date)
            }
        end
    end

    # One statement row per account of a kind, ordered by account code so the
    # statement reads down the chart of accounts.
    #
    # `natural_balance` returns the figure in the kind's own direction, so a
    # revenue account reports +174,500 rather than -174,500 and the view prints
    # what it is given.
    def kind_rows(kind, from_date: nil, to_date: nil)
        KeeprAccount.where(kind: kind).order(:code).map do |acc|
            { account: acc,
              balance: acc.natural_balance(from_date: from_date, to_date: to_date) }
        end
    end

    # Dates for the three statements, reusing the trial balance's parser so all
    # the Keepr reports reject a bad date the same way.
    #
    # Returns [from, to, error]. The error is a user-facing sentence; the dates
    # fall back to the defaults so the form still renders and can be corrected.
    def statement_dates(default_from:, default_to:, to_only: false)
        from = to_only ? nil : parse_report_date(params[:from_date])
        to   = parse_report_date(params[:to_date])

        if from == :invalid || to == :invalid
            return [default_from, default_to, 'Enter the dates as YYYY-MM-DD.']
        end

        from = default_from if from.nil?
        to   = default_to   if to.nil?

        if !to_only && from.present? && to.present? && from > to
            return [from, to, 'The start date is after the end date — swap them and generate again.']
        end

        [from, to, nil]
    end

    # Use callbacks to share common setup or constraints between actions.
    def set_model_object
        # with_deleted: acts_as_paranoid hides soft-deleted rows, so re-issuing a
        # DELETE for a row that is already gone raised RecordNotFound -> 404 ->
        # crm_scaffold.js fell back to a real form POST, whose html redirect stored a
        # session flash that then appeared on the next page load.
        @model_object = @model_name.constantize.with_deleted.find(params[:id])
    end

    def set_basic_data
        @table_name = 'keepr_accounts'
        @object_name = 'keepr_account'
        @model_name = 'KeeprAccount'
        @pos_setting = PosSetting.first
        @pos_setting_sys_type = @pos_setting.sys_type.downcase
        @display_name = @pos_setting.display_name
    end

    # Never trust parameters from the scary internet, only allow the white list through.
    def model_object_params
        params.require(@object_name).permit(:id, :number, :ancestry, :name, :kind, :keepr_group_id, :accountable_type, :accountable_id, :keepr_tax_id, :created_at, :updated_at, :code, :parent_id, :extra_settings, :comment, :deleted_at)
    end    

    def dynamic_pdf
        @pos_setting = PosSetting.first
        request.format = 'pdf'
        respond_to do |format|
        format.html
        format.pdf do
            render pdf: 'test-dynamic-pdf',
                    template: 'keepr_accounts/dynamic.pdf.erb',
                    page_size: 'A4',
                    orientation: 'Portrait',
                    margin: {
                    margin_top: @pos_setting&.pdf_margin_top.to_f,
                    margin_right: @pos_setting&.pdf_margin_right.to_f,
                    margin_bottom: @pos_setting&.pdf_margin_bottom.to_f,
                    margin_left: @pos_setting&.pdf_margin_left.to_f
                    },
                    encoding: 'UTF-8',
                    footer: {
                    right: '[page] of [topage]'
                    },
                    show_as_html: (params[:debug].present? || false)
        end
        end
    end

    def download_cities_csv_file
        @cities = @q.result
        header_for_csv = %w[Id Title Comment]
        data_for_csv = get_data_for_cities_csv
        generate_csv(data_for_csv, header_for_csv,
                    "Cities-Total-#{@cities.count}-#{DateTime.now.strftime('%d-%m-%Y-%H-%M')}")
    end

    def download_cities_pdf_file
        sort_pdfs_data
        company_type = super_admin_company_name
        file_name = "Cities-Total-#{DateTime.now.strftime('%d-%m-%Y-%H-%M')}.pdf"
        GeneratePdfJob.perform_later(@sorted_data.as_json, file_name, 'cities/index.pdf.erb', 'A4', false, company_type, @pos_setting)
        flash[:notice] = "Your PDF will start downloading shortly."
        redirect_to cities_path
    end

    def send_email_file
        EmailJob.perform_later(@q.result.as_json, 'cities/index.pdf.erb', params[:email_value],
                                params[:email_choice], params[:subject], params[:body],
                                current_user, "Cities-Total-#{@q.result.count}-#{DateTime.now.strftime('%d-%m-%Y-%H-%M')}")
        flash[:notice] = if params[:email_value].present?
                            "Email has been sent to #{params[:email_value]}"
                        else
                            "Email has been sent to #{current_user.email}"
                        end
        redirect_to cities_path
    end

    def export_file
        export_data('City')
    end

end