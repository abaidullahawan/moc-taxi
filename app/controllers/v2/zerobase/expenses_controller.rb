# frozen_string_literal: true

# Expenses Controller
class V2::Zerobase::ExpensesController < ApplicationController

    # An expense entry's debit is written to `amount` by the expense form;
    # `debit` exists on the table but the form never fills it. The list rows
    # have always read COALESCE(debit, amount) — the detail page and the year
    # branch of the drill-down read `debit` alone, so both showed 0.00 for a
    # debit the list showed in full, and drilling Year -> Month made the same
    # figure appear out of nowhere (the month/day branches read `amount`).
    # One expression for all of them.
    ENTRY_DEBIT = Arel.sql('COALESCE(expense_entries.debit, expense_entries.amount, 0)')
    include PrefillsTransactionDate
    include PdfCsvGeneralMethod
    include CrmIndexTabs
    helper V2::Zerobase::ExpenseTypesHelper

    before_action :check_access
    before_action :set_per_page_pagination, only: %i[index]
    before_action :set_basic_data
    before_action :new_edit_index, only: %i[new show index edit create]
    before_action :set_model_object, only: %i[show edit update destroy]
    before_action :set_all_expense_types, only: %i[new edit create update]
    before_action :set_accounts, only: %i[index edit new create]


    # One tab per request — see CrmIndexTabs. This index previously built both
    # listings, both sets of credit/debit/balance totals, the templates, the
    # reports, two directory globs AND the whole expense-type tree on every
    # request, then showed one pane of it.
    def index
        handle_index_exports

        load_tab_data
    end

    def show
        @versions = PaperTrail::Version
                    .where(item_type: @model_name, item_id: @model_object.id)
                    .order(created_at: :desc)
                    .limit(20)

        user_ids = @versions.pluck(:whodunnit).uniq.compact
        users = User.where(id: user_ids).pluck(:id, :name)
        @user_list = users.to_h

        entries_scope = @model_object.expense_entries
        ordered_entries = entries_scope.order(created_at: :desc)

        total_credit = entries_scope.sum(:credit).to_f
        total_debit  = entries_scope.sum(ENTRY_DEBIT).to_f

        @entry_summary = {
            total_credit: total_credit,
            total_debit: total_debit,
            balance: total_credit - total_debit
        }

        @entries_total        = entries_scope.count
        @recent_transactions  = ordered_entries.limit(7)
        @entries_index_path   = expense_entries_path(q: { expense_id_eq: @model_object.id })

        prepare_summary(entries_scope)
    end

    def update_balance
        @credit_sum = ExpenseEntry.where(expense_type_id: @model_object.id).sum(:credit)
        @debit_sum  = ExpenseEntry.where(expense_type_id: @model_object.id).sum(:debit)
        @updated_balance = @credit_sum.to_f - @debit_sum.to_f

        render json: { updated_balance: @updated_balance }
    end

    def new
        if params['expense_id'].present?
            expense_vouchers_data
        else
            @model_object = @model_name.constantize.new
            @expense_entry = @model_object.expense_entries.build
            
            # Set credit or debit based on parameters
            if params[:credit].present?
                @expense_entry.credit = 0.0
                @is_credit = true
            else
                @expense_entry.amount = 0.0
                @is_debit = true
            end
        end
        @all_expense_types = ExpenseType.all
        @account = current_user.user_account
        @suppliers = SysUser.where(user_group: ['Supplier', 'Both']).order(:name)
        apply_transaction_date_to(@expense_entry) if defined?(@expense_entry) && @expense_entry
    end

    def edit
        @all_expense_types = ExpenseType.all
        @suppliers = SysUser.where(user_group: ['Supplier', 'Both']).order(:name)
        # Check expense entries to determine if it's credit or debit
        has_credit_entry = @model_object.expense_entries.any? { |entry| entry.credit.present? && entry.credit.to_f > 0 }
        has_debit_entry = @model_object.expense_entries.any? { |entry| entry.amount.present? && entry.amount.to_f > 0 }
        
        if has_credit_entry && !has_debit_entry
            @is_credit = true
            @is_debit = false
        elsif has_debit_entry && !has_credit_entry
            @is_credit = false
            @is_debit = true
        elsif @model_object.credit.present?
            @is_credit = true
            @is_debit = false
        else
            @is_credit = false
            @is_debit = true
        end
    end

    def create
        @model_object = @model_name.constantize.new(model_object_params)
        begin
            @model_object.save!
            # Handle account payment jobs
            accounts = @model_object&.expense_entries&.pluck(:account_id)
            accounts.each do |account|
                PaymentBalanceJob.set(wait: 1.minutes).perform_later(current_user.superAdmin.company_type)
            end
            
            respond_to do |format|
                format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.underscore.humanize} was successfully created." }
                format.json { render :show, status: :created, location: @model_object }
            end
        rescue ActiveRecord::RecordInvalid => _e
            # Set variables needed for error rendering
            @all_expense_types = ExpenseType.all
            @account = current_user.user_account
            @suppliers = SysUser.where(user_group: ['Supplier', 'Both']).order(:name)
            @accounts = Account.all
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
            
            # Handle account payment jobs
            accounts = @model_object&.expense_entries&.pluck(:account_id)
            accounts.each do |account|
                AccountPaymentJob.perform_later(current_user.superAdmin.company_type, account)
            end

            respond_to do |format|
                format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"),
                                        notice: "#{@model_name.underscore.humanize} was successfully updated." }
                format.json { render :show, status: :ok, location: @model_object }
            end
        rescue ActiveRecord::RecordInvalid => _e
            # Set variables needed for error rendering
            @all_expense_types = ExpenseType.all
            @suppliers = SysUser.where(user_group: ['Supplier', 'Both']).order(:name)
            @accounts = Account.all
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
        rescue ActiveRecord::RecordInvalid => _e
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

    # The form aside's month figure: every other expense dated in the current
    # month (created_at, the form's "Expense date") on the side this one is
    # booked on (credit, or the `expense` debit column). The page adds this
    # form's running total to it while the form's own date is in that month.
    # This expense's saved amount is left out so editing it does not count it
    # twice. Same columns the index totals read. A helper so a re-rendered
    # form after a failed save has it too.
    def overall_expense_base
        @overall_expense_base ||= begin
            column = @is_credit ? :credit : :expense
            scope = Expense.where(created_at: Time.zone.now.all_month)
            scope = scope.where.not(id: @model_object.id) if @model_object&.persisted?
            scope.sum(column).to_f
        end
    end
    helper_method :overall_expense_base

    private

    # ---- Index tabs (see CrmIndexTabs) --------------------------------------

    # The date window and the two Ransack searches every tab needs, plus the
    # counts the tab strip prints. Unchanged logic — only the pagination and the
    # per-pane work moved out into the loaders below.
    def load_tab_common
        model = @model_name.constantize

        @expense_types              = ExpenseType.all
        @options_for_select         = model.all
        @options_for_archive_select = model.only_deleted

        # Days in the app's zone (Time.zone, Karachi), as the reports and the
        # other lists filter them. String#to_datetime / DateTime.now are UTC
        # on the server, so "1 Nov" here used to start at 05:00 Karachi time:
        # on prod ews, expenses 1261 + 1262 (1 Nov 01:41 / 03:30) fell out of
        # November and the list showed 21,200 less than the Product Report.
        @start_date = params.dig(:q, :created_at_gteq).presence&.in_time_zone&.beginning_of_day || Time.zone.now.beginning_of_month
        @end_date   = params.dig(:q, :created_at_lteq).presence&.in_time_zone&.end_of_day || Time.zone.now.end_of_day

        base_query = model.order('id desc')

        if params[:q].present?
            params[:q][:created_at_gteq] = params[:q][:created_at_gteq].in_time_zone.beginning_of_day if params[:q][:created_at_gteq].present?
            params[:q][:created_at_lteq] = params[:q][:created_at_lteq].in_time_zone.end_of_day if params[:q][:created_at_lteq].present?

            query = base_query.distinct
            query = query.where(max_expense: nil) if @pos_setting&.extra_settings&.try(:[], 'max_expense').present?
            @q = query.ransack(params[:q])
            @deleted = model.only_deleted.order('id desc').ransack(params[:d], search_key: :d)
        else
            query = base_query.where(created_at: @start_date..@end_date).distinct
            query = query.where(max_expense: nil) if @pos_setting&.extra_settings&.try(:[], 'max_expense').present?
            @q = query.ransack(params[:q])
            @deleted = model.only_deleted.order('id desc').where(created_at: @start_date..@end_date).ransack(params[:d], search_key: :d)
        end

        @q.sorts       = 'id desc' if @q.sorts.empty?
        @deleted.sorts = 'id desc' if @deleted.sorts.empty?

        @model_listing_total = @q.result.count
        @deleted_total       = @deleted.result.count
    end

    def load_records_tab
        @model_listing = @q.result.page(params[:page]).per(@custom_pagination)
        set_account_sums(@model_listing, @model_name.constantize.none)
        @table_totals = calculate_table_totals(@model_listing)
        @expense_totals = {
            credit:  @model_listing.sum { |expense| expense.credit.to_f },
            debit:   @model_listing.sum { |expense| expense.expense.to_f },
            balance: @model_listing.sum { |expense| expense.credit.to_f - expense.expense.to_f }
        }
    end

    def load_archived_tab
        @deleted_data = @deleted.result.page(params[:page]).per(@custom_pagination)
        set_account_sums(@model_name.constantize.none, @deleted_data)
        @archived_expense_totals = {
            credit:  @deleted_data.sum { |expense| expense.credit.to_f },
            debit:   @deleted_data.sum { |expense| expense.expense.to_f },
            balance: @deleted_data.sum { |expense| expense.credit.to_f - expense.expense.to_f }
        }
    end

    def load_tree_tab
        raw_totals = ExpenseType
            .joins(:expense_entries)
            .group(:id)
            .select(:id, 'SUM(amount) AS total_debit', 'SUM(credit) AS total_credit')
            .map do |et|
                [
                    et.id,
                    {
                        debit:   et.total_debit.to_f,
                        credit:  et.total_credit.to_f,
                        balance: et.total_credit.to_f - et.total_debit.to_f
                    }
                ]
            end
            .to_h

        @expense_type_totals =
            if @expense_types.present? && raw_totals.present?
                calculate_direct_child_totals(@expense_types, raw_totals)
            else
                {}
            end
    end

    def load_reports_tab
        @reports = Report.where(report_model: @table_name)
    end

    def load_templates_tab
        @csv_templates = CsvTemplate.where(table_name: @table_name)
        @pdf_templates = PdfTemplate.where(table_name: @table_name)
    end

    # The Import / Export pane lists what has already been generated. It does
    # NOT read the template collections (only the Templates pane does), so this
    # is just the two directory globs — worth doing only for this pane.
    def load_import_tab
        @company_type = super_admin_company_name
        pdf_paths = export_file_paths(:pdf, "#{@table_name}_controller")
        csv_paths = export_file_paths(:csv, "#{@table_name}_controller")

        @all_files = (pdf_paths + csv_paths)
                        .sort_by { |path| File.mtime(path) }
                        .reverse
                        .map { |path| File.basename(path) }
    end

    # ?csv= / ?pdf= / ?email= / ?export_data= can arrive on any tab. The two
    # file exports sort first, exactly as before.
    def handle_index_exports
        return unless request[:csv].present? || params[:pdf].present? ||
                      params[:email].present? || params[:export_data].present?

        load_tab_common_once
        @model_listing ||= @q.result.page(params[:page]).per(@custom_pagination)

        if request[:csv].present?
            sort_data_according
            # method_name from ?csv= (was params[:pdf], blank on a CSV request,
            # so the template lookup was for "expenses#" and raised).
            download_csv_file(table_name: @table_name, method_name: params[:csv], controller_name: "#{@table_name}_controller")
        end
        if params[:pdf].present?
            sort_data_according
            download_pdf_file(table_name: @table_name, method_name: params[:pdf], controller_name: "#{@table_name}_controller")
        end
        send_email_file if params[:email].present?
        export_file if params[:export_data].present?
    end

    def expense_vouchers_data
        object = ExpenseVoucher.find(params['expense_id'].to_i)
        data = object.as_json.transform_keys( {'amount'=> 'expense'} )
        @model_object = @model_name.constantize.new(data.excluding('id'))
        # A voucher line keeps its debit in `debit`, but on ExpenseEntry the
        # debit side is `amount` (its `debit` column is unused) — copied as-is,
        # the bill's Debit field opened empty. The zero side goes to nil, not
        # 0.0: ExpenseEntry#credit.present? would otherwise take a 0.0 credit
        # as the line's value.
        object2 = object.expense_entry_vouchers.as_json.map do |ab|
            line = ab.excluding('expense_voucher_id', 'id', 'debit', 'amount', 'credit')
            line['amount'] = ab['debit'].to_f.positive? ? ab['debit'] : nil
            line['credit'] = ab['credit'].to_f.positive? ? ab['credit'] : nil
            line
        end
        @model_object.expense_entries.build(object2)

        # The voucher this bill is being raised against, so the form can say so
        # instead of carrying it only as an invisible hidden field.
        @source_voucher = object

        # This branch never set @is_credit / @is_debit, and the form renders the
        # hidden field that CARRIES the total (#expense_amount) only when one of
        # them is true — so on /expenses/new?expense_id=N there was no such
        # field, initLineTotals had nothing to write into, and the "Expense
        # total" panel sat at 0.00 while the entry below it plainly read
        # 100,000. The side is taken from the entries just copied over, matching
        # what _expense_entries_new decides per row.
        @is_credit = @model_object.expense_entries.any? { |e| e.credit.to_f.positive? }
        @is_debit  = !@is_credit
    end

    def prepare_summary(entries_scope)
        @filter_by_year  = params[:year].presence
        @filter_by_month = params[:month].presence
        @filter_by_day   = params[:day].presence

        expense_type_id = @model_object.id

        if @filter_by_year && @filter_by_month && @filter_by_day
            full_day_report(expense_type_id, entries_scope)
        elsif @filter_by_year && @filter_by_month
            full_monthly_report(expense_type_id, entries_scope)
        elsif @filter_by_year
            full_month_report(expense_type_id, entries_scope)
        else
            full_year_report(expense_type_id, entries_scope)
        end
    end
    

    def balance_before(entries_scope, time)
        return 0.0 if time.blank?

        scope = entries_scope.where('created_at < ?', time)
        scope.sum(:credit).to_f - scope.sum(ENTRY_DEBIT).to_f
    end

    def balance_until(entries_scope, time)
        return 0.0 if time.blank?

        scope = entries_scope.where('created_at <= ?', time)
        scope.sum(:credit).to_f - scope.sum(ENTRY_DEBIT).to_f
    end

    def full_year_report(expense_type_id, entries_scope)
        @current_year = Time.current.year
        @user_summary = {}

        oldest_created_at = entries_scope.minimum(:created_at)

        if oldest_created_at.present?
            oldest_year = oldest_created_at.year

            (oldest_year..@current_year).each do |year|
                start_date = Date.new(year, 1, 1).beginning_of_day
                end_date   = Date.new(year, 12, 31).end_of_day

                range_scope = entries_scope.where(created_at: start_date..end_date)
                debit  = range_scope.sum(ENTRY_DEBIT).to_f
                credit = range_scope.sum(:credit).to_f

                next if debit.zero? && credit.zero?

                closing = balance_until(entries_scope, end_date)

                @user_summary[year] = {
                    expense_type_id: expense_type_id,
                    debit: debit,
                    credit: credit,
                    movement: credit - debit,
                    closing_balance: closing
                }
            end

            start_boundary = Date.new(oldest_year, 1, 1).beginning_of_day
            @opening_balance = balance_before(entries_scope, start_boundary)
            @closing_balance = balance_until(entries_scope, Date.new(@current_year, 12, 31).end_of_day)
        else
            @opening_balance = 0.0
            @closing_balance = 0.0
        end

        totals_from_summary
    end

    def full_month_report(expense_type_id, entries_scope)
        @current_year = params[:year].presence&.to_i || Time.current.year
        @user_summary = {}

        (1..12).each do |month|
            start_date = Date.new(@current_year, month, 1).beginning_of_day
            end_date   = start_date.end_of_month.end_of_day

            range_scope = entries_scope.where(created_at: start_date..end_date)
            debit  = range_scope.sum(ENTRY_DEBIT).to_f
            credit = range_scope.sum(:credit).to_f

            next if debit.zero? && credit.zero?

            closing = balance_until(entries_scope, end_date)

            @user_summary[month] = {
                expense_type_id: expense_type_id,
                month_name: Date::MONTHNAMES[month],
                debit: debit,
                credit: credit,
                movement: credit - debit,
                closing_balance: closing
            }
        end

        start_boundary = Date.new(@current_year, 1, 1).beginning_of_day
        @opening_balance = balance_before(entries_scope, start_boundary)
        @closing_balance = balance_until(entries_scope, Date.new(@current_year, 12, 31).end_of_day)

        totals_from_summary
    end

    def full_monthly_report(expense_type_id, entries_scope)
        @current_year  = params[:year].presence&.to_i  || Time.current.year
        @current_month = params[:month].presence&.to_i || Time.current.month
        @user_summary  = {}

        start_of_month = Date.new(@current_year, @current_month, 1)
        end_of_month   = start_of_month.end_of_month

        (1..end_of_month.day).each do |day|
            date  = Date.new(@current_year, @current_month, day)
            range = date.beginning_of_day..date.end_of_day

            range_scope = entries_scope.where(created_at: range)
            debit  = range_scope.sum(ENTRY_DEBIT).to_f
            credit = range_scope.sum(:credit).to_f

            next if debit.zero? && credit.zero?

            closing = balance_until(entries_scope, range.end)

            @user_summary[day] = {
                expense_type_id: expense_type_id,
                date: date.strftime("%d %b"),
                debit: debit,
                credit: credit,
                movement: credit - debit,
                closing_balance: closing,
                date_obj: date
            }
        end

        @opening_balance = balance_before(entries_scope, start_of_month.beginning_of_day)
        @closing_balance = balance_until(entries_scope, end_of_month.end_of_day)

        totals_from_summary
    end

    def full_day_report(expense_type_id, entries_scope)
        @current_year  = params[:year].presence&.to_i  || Time.current.year
        @current_month = params[:month].presence&.to_i || Time.current.month
        @current_day   = params[:day].presence&.to_i   || Time.current.day
        @user_summary  = {}

        date  = Date.new(@current_year, @current_month, @current_day)
        range = date.beginning_of_day..date.end_of_day

        range_scope = entries_scope.where(created_at: range)
        debit  = range_scope.sum(ENTRY_DEBIT).to_f
        credit = range_scope.sum(:credit).to_f
        movement = credit - debit
        closing_balance = balance_until(entries_scope, range.end)

        @user_summary[date.strftime("%d %b %Y")] = {
            expense_type_id: expense_type_id,
            debit: debit,
            credit: credit,
            movement: movement,
            closing_balance: closing_balance,
            date_obj: date
        }

        @opening_balance = balance_before(entries_scope, range.begin)
        @closing_balance = closing_balance

        @total_debit   = debit
        @total_credit  = credit
        @total_movement = movement
    end

    def totals_from_summary
        values = @user_summary.values

        @total_debit   = values.sum { |row| row[:debit].to_f }
        @total_credit  = values.sum { |row| row[:credit].to_f }
        @total_movement = @total_credit - @total_debit
    end

    def set_account_sums(*collections)
        ids = collections.compact.flat_map { |collection| Array(collection).map(&:id) }.uniq
        @account_sums = {}
        return if ids.blank?

        totals = ExpenseEntry
                    .where(expense_type_id: ids)
                    .group(:expense_type_id)
                    .pluck(
                        :expense_type_id,
                        Arel.sql('COALESCE(SUM(credit), 0)'),
                        Arel.sql('COALESCE(SUM(amount), 0)')
                    )

        @account_sums = totals.each_with_object({}) do |(id, credit, debit), acc|
            acc[id] = {
                total_credit: credit.to_f,
                total_debit:  debit.to_f,
                total_balance: credit.to_f - debit.to_f
            }
        end
    end

    def calculate_table_totals(records)
        totals = { credit: 0.0, debit: 0.0, balance: 0.0 }
        return totals if @account_sums.blank?

        Array(records).each do |record|
            sums = @account_sums[record.id]
            next if sums.blank?

            totals[:credit]  += sums[:total_credit].to_f
            totals[:debit]   += sums[:total_debit].to_f
            totals[:balance] += sums[:total_balance].to_f
        end

        totals
    end

    def calculate_direct_child_totals(root_expense_types, raw_totals)
        totals = {}

        # Sort so that nodes with fewer children come first
        sorted_types = root_expense_types.sort_by { |type| type&.children&.count }

        sorted_types.each do |type|
        own = raw_totals[type.id] || { debit: 0, credit: 0, balance: 0 }

        child_sum = { debit: 0.0, credit: 0.0, balance: 0.0 }

        type.children.each do |child|
            if totals[child.id]
            # Use already calculated totals for child
            child_sum[:debit]   += totals[child.id][:debit]
            child_sum[:credit]  += totals[child.id][:credit]
            child_sum[:balance] += totals[child.id][:balance]
            elsif raw_totals[child.id]
            # Child has direct totals in DB
            child_sum[:debit]   += raw_totals[child.id][:debit]
            child_sum[:credit]  += raw_totals[child.id][:credit]
            child_sum[:balance] += raw_totals[child.id][:balance]
            else
            # No direct totals → sum grandchildren's raw data
            child.children.each do |grandchild|
                grand_data = raw_totals[grandchild.id]
                if grand_data
                child_sum[:debit]   += grand_data[:debit]
                child_sum[:credit]  += grand_data[:credit]
                child_sum[:balance] += grand_data[:balance]
                end
            end
            end
        end

        totals[type.id] = {
            debit:   own[:debit]   + child_sum[:debit],
            credit:  own[:credit]  + child_sum[:credit],
            balance: own[:balance] + child_sum[:balance]
        }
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
        @table_name = 'expenses'
        @object_name = 'expense'
        @model_name = 'Expense'
    end

    def set_all_expense_types
        @all_expense_types = ExpenseType.order(:title)
        @all_expense_types = @all_expense_types.where.not(id: @model_object.id) if defined?(@model_object) && @model_object&.id.present?
    end

    def set_accounts
        @accounts = Account.all
        return unless current_user&.extra_settings.try(:[], 'account_ids').present?

        @accounts = Account.where(id: current_user.extra_settings['account_ids'])
    end

    # Never trust parameters from the scary internet, only allow the white list through.
    def model_object_params
        # :code was missing, so the "Expense code" field the form renders — and
        # marks required, and pre-fills with the next EXP-0000 — was discarded on
        # every save, leaving the Code column on the list blank for anything
        # created here. expense_vouchers permits its :code already.
        params.require(@object_name).permit(:code, :expense_type, :credit, :debit, :expense_voucher_id, :expense, :account_id, :comment, :expense_type_id, :created_at, :max_expense, :max_credit, :supplier_id, images: [],
                                            expense_entries_attributes: %i[id expense_id amount comment credit debit max_credit status account_id expense_type_id supplier_id _destroy],
                                            follow_ups_attributes: %i[id reminder_type task_type task_type_id priority created_by
                                                                      assigned_to_id date comment followable_id
                                                                      followable_type])
    end

    def new_edit_index
        @expense_types = ExpenseType.all
        @accounts = Account.all
        created_by_ids = current_user&.created_by_ids_list_to_view
        roles_mask = current_user&.allowed_to_view_roles_mask_for
        @users = User.where(roles_mask: roles_mask).where('company_type=? or created_by_id=?', current_user&.company_type,
                                                          created_by_ids)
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

    def sort_data_according
        @sorted_data = []
        @q.result.each do |d|
            @sorted_data << {
                id: d.id,
                type_wise: d.expense_entries.joins(:expense_type).group(:expense_type).sum(:amount).map do |item|
                             item.first.title.to_s + ':' + item.last.to_s
                           end,
                credit: d.credit.to_f.round(2),
                debit: d.expense.to_f.round(2),
                paid_by: Account.where(id: d.expense_entries.distinct.pluck(:account_id)).pluck(:title).to_s,
                expense_remark: d.comment,
                comment: d.expense_entries.distinct.pluck(:comment),
                date: d.created_at.strftime('%d%b%y') != d.updated_at.strftime('%d%b%y') ? d.updated_at.strftime('%d%b%y at %H:%M%p') : d.created_at.strftime('%d%b%y at %H:%M%p')
            }
        end
        @sorted_data
    end
end