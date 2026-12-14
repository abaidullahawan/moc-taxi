# frozen_string_literal: true

# Cities Controller
class V2::Zerobase::ExpenseVouchersController < ApplicationController
    include PdfCsvGeneralMethod
    include CrmIndexTabs
    helper V2::Zerobase::ExpenseVouchersHelper

    before_action :check_access
    before_action :set_per_page_pagination, only: %i[index]
    before_action :set_basic_data
    before_action :new_edit_index, only: %i[new show index edit create]
    before_action :set_model_object, only: %i[show edit update destroy update_balance]
    before_action :set_expense_types, only: %i[index new edit create update]
    before_action :set_all_expense_vouchers, only: %i[new edit create update]

    # One tab per request — see CrmIndexTabs. This index had the heaviest
    # per-pane cost in the module: it eager-loaded
    # expenses -> expense_entries -> account for BOTH the live and the deleted
    # listings, built both totals rows, and then also walked the whole tree
    # (load_tree_view_data), on every request whichever pane was showing.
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

        entries_scope = @model_object.expense_entry_vouchers
        ordered_entries = entries_scope.order(created_at: :desc)

        total_credit = entries_scope.sum(:credit).to_f
        total_debit  = entries_scope.sum(:debit).to_f

        @entry_summary = {
            total_credit: total_credit,
            total_debit: total_debit,
            balance: total_credit - total_debit
        }

        @entries_total        = entries_scope.count
        @recent_transactions  = ordered_entries.limit(7)
        @entries_index_path   = expense_entry_vouchers_path(q: { expense_voucher_id_eq: @model_object.id })

        prepare_summary(entries_scope)
    end

    def update_balance
        @credit_sum = ExpenseEntry.where(expense_type_id: @model_object.id).sum(:credit)
        @debit_sum  = ExpenseEntry.where(expense_type_id: @model_object.id).sum(:amount)
        @updated_balance = @credit_sum.to_f - @debit_sum.to_f

        render json: { updated_balance: @updated_balance }
    end

    def new
        @model_object = @model_name.constantize.new
        @expense_entry_voucher = @model_object.expense_entry_vouchers.build
        
        # Set credit or debit based on parameters
        if params[:credit].present?
            @expense_entry_voucher.credit = 0.0
            @is_credit = true
        elsif params[:debit].present?
            @expense_entry_voucher.debit = 0.0
            @is_debit = true
        end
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
        rescue ActiveRecord::RecordInvalid => _e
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
        rescue ActiveRecord::RecordInvalid => _e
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

    # Children of ONE Tree view branch, fetched when that branch is opened.
    #
    # The tree renders collapsed, and each branch carries only its own totals
    # until you open it. That is what keeps the first paint cheap: before this,
    # the tree tab loaded EVERY voucher entry in the system (grouped by type)
    # and rendered them all, whether or not any branch was looked at.
    #
    # Returns the <li> rows for one type: its child types, then its own entries.
    def tree_children
        type = ExpenseType.find(params[:expense_type_id])

        raw_totals = ExpenseEntryVoucher
                        .where.not(expense_type_id: nil)
                        .group(:expense_type_id)
                        .pluck(
                            :expense_type_id,
                            Arel.sql('COALESCE(SUM(credit), 0)'),
                            Arel.sql('COALESCE(SUM(debit), 0)')
                        )
                        .each_with_object({}) do |(id, credit, debit), acc|
                            acc[id] = { credit: credit.to_f, debit: debit.to_f }
                        end

        scoped_types = ExpenseType.where(id: [type.id] + descendant_type_ids(type)).includes(:children)
        totals = calculate_entry_totals(scoped_types, raw_totals)

        entries = ExpenseEntryVoucher.where(expense_type_id: type.id)
                                     .includes(:expense_voucher)
                                     .order(:created_at)

        render partial: "v2/zerobase/expense_vouchers/partials/tree_children",
               locals: {
                   expense_type: type,
                   totals: totals,
                   entries: entries,
                   show_empty: params[:show_empty].present?,
                   peak: params[:peak].to_f
               },
               layout: false
    end

    private

    # Every type below this one, so the branch's own subtotals can be rolled up
    # without loading the whole hierarchy.
    def descendant_type_ids(type)
        kids = Array(type.children)
        kids.map(&:id) + kids.flat_map { |k| descendant_type_ids(k) }
    end

    # ---- Index tabs (see CrmIndexTabs) --------------------------------------

    # The pickers the filter bars need, and the two counts the tab strip prints.
    #
    # The counts are taken WITHOUT the eager-load chain: `includes(...).count`
    # makes the database build the whole join just to count rows on the parent
    # table. The listing tabs add the eager-load for themselves, where the
    # associations are actually read.
    def load_tab_common
        model = @model_name.constantize

        @expense_vouchers           = model.all
        @options_for_select         = model.all
        @options_for_archive_select = model.only_deleted

        @q       = model.ransack(params[:q])
        @deleted = model.only_deleted.ransack(params[:d], search_key: :d)

        @q.sorts       = 'id desc' if @q.sorts.empty? && @q.result.any?
        @deleted.sorts = 'id desc' if @deleted.sorts.empty? && @deleted.result.any?

        @model_listing_total = @q.result.count
        @deleted_total       = @deleted.result.count
    end

    def load_records_tab
        @q = @model_name.constantize
                 .includes(:expense_entry_vouchers, expenses: [expense_entries: :account])
                 .ransack(params[:q])
        @q.sorts = 'id desc' if @q.sorts.empty? && @q.result.any?

        @model_listing = @q.result.page(params[:page]).per(@custom_pagination)
        set_expense_vouchers_sums(@model_listing, @model_name.constantize.none)
        @table_totals = calculate_table_totals(@model_listing)
    end

    def load_archived_tab
        @deleted = @model_name.constantize.only_deleted
                       .includes(:expense_entry_vouchers, expenses: [expense_entries: :account])
                       .ransack(params[:d], search_key: :d)
        @deleted.sorts = 'id desc' if @deleted.sorts.empty? && @deleted.result.any?

        @deleted_data = @deleted.result.page(params[:page]).per(@custom_pagination)
        set_expense_vouchers_sums(@model_name.constantize.none, @deleted_data)
        @deleted_totals = calculate_table_totals(@deleted_data)
    end

    def load_tree_tab
        load_tree_view_data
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

    # ?csv= / ?pdf= / ?email= / ?export_data= can arrive on any tab.
    def handle_index_exports
        return unless request[:csv].present? || params[:pdf].present? ||
                      params[:email].present? || params[:export_data].present?

        load_tab_common_once
        @model_listing ||= @q.result.page(params[:page]).per(@custom_pagination)

        # method_name from ?csv= (was params[:pdf], which is blank on a CSV
        # request, so the template lookup was for "expense_vouchers#" and raised).
        download_csv_file(table_name: @table_name, method_name: params[:csv], controller_name: "#{@table_name}_controller") if request[:csv].present?
        download_pdf_file(table_name: @table_name, method_name: params[:pdf], controller_name: "#{@table_name}_controller") if params[:pdf].present?
        send_email_file if params[:email].present?
        export_file if params[:export_data].present?
    end

    def load_tree_view_data
        raw_totals = ExpenseEntryVoucher
                        .where.not(expense_type_id: nil)
                        .group(:expense_type_id)
                        .pluck(
                            :expense_type_id,
                            Arel.sql('COALESCE(SUM(credit), 0)'),
                            Arel.sql('COALESCE(SUM(debit), 0)')
                        )

        raw_totals_hash = raw_totals.each_with_object({}) do |(type_id, credit_sum, debit_sum), acc|
            acc[type_id] = {
                credit: credit_sum.to_f,
                debit:  debit_sum.to_f
            }
        end

        @has_entry_tree_data = raw_totals_hash.present?

        base_types = (@expense_types.presence || ExpenseType.order(:title))
        @tree_expense_types = base_types.includes(:children)

        @expense_entry_totals = calculate_entry_totals(@tree_expense_types, raw_totals_hash)

        # The tree renders COLLAPSED and fetches a branch's rows when it is
        # opened (#tree_children), so the index no longer loads every voucher
        # entry in the system to draw it. Two aggregates replace that: how many
        # entries each type holds, and the largest single entry — enough to
        # decide which nodes are branches, label them, and scale the bars.
        @expense_entry_counts = ExpenseEntryVoucher.where.not(expense_type_id: nil)
                                                   .group(:expense_type_id).count
        @expense_entry_peak = ExpenseEntryVoucher
                                  .maximum(Arel.sql('ABS(COALESCE(credit,0)) + ABS(COALESCE(debit,0))')).to_f

        # Kept empty on the index: the rows arrive per branch. _tree_children
        # passes the real thing for the branch it renders. The query that used
        # to load every entry here (and eager-load its voucher) is gone — that
        # was the whole cost this change removes.
        @expense_entries_by_type = {}
    end

    def calculate_entry_totals(expense_types, raw_totals)
        totals = {}

        expense_types.sort_by { |type| type.children.count }.each do |type|
            own = raw_totals[type.id] || { debit: 0.0, credit: 0.0 }

            child_sum = { debit: 0.0, credit: 0.0 }
            type.children.each do |child|
                child_totals = totals[child.id] || raw_totals[child.id]
                next if child_totals.blank?

                child_sum[:debit]  += child_totals[:debit]
                child_sum[:credit] += child_totals[:credit]
            end

            totals[type.id] = {
                debit:  own[:debit]  + child_sum[:debit],
                credit: own[:credit] + child_sum[:credit]
            }
        end

        totals
    end

    def prepare_summary(entries_scope)
        @filter_by_year  = params[:year].presence
        @filter_by_month = params[:month].presence
        @filter_by_day   = params[:day].presence

        expense_voucher_id = @model_object.id

        if @filter_by_year && @filter_by_month && @filter_by_day
            full_day_report(expense_voucher_id, entries_scope)
        elsif @filter_by_year && @filter_by_month
            full_monthly_report(expense_voucher_id, entries_scope)
        elsif @filter_by_year
            full_month_report(expense_voucher_id, entries_scope)
        else
            full_year_report(expense_voucher_id, entries_scope)
        end
    end

    def balance_before(entries_scope, time)
        return 0.0 if time.blank?

        scope = entries_scope.where('created_at < ?', time)
        scope.sum(:credit).to_f - scope.sum(:debit).to_f
    end

    def balance_until(entries_scope, time)
        return 0.0 if time.blank?

        scope = entries_scope.where('created_at <= ?', time)
        scope.sum(:credit).to_f - scope.sum(:debit).to_f
    end

    def full_year_report(expense_voucher_id, entries_scope)
        @current_year = Time.current.year
        @user_summary = {}

        oldest_created_at = entries_scope.minimum(:created_at)

        if oldest_created_at.present?
            oldest_year = oldest_created_at.year

            (oldest_year..@current_year).each do |year|
                start_date = Date.new(year, 1, 1).beginning_of_day
                end_date   = Date.new(year, 12, 31).end_of_day

                range_scope = entries_scope.where(created_at: start_date..end_date)
                debit  = range_scope.sum(:debit).to_f
                credit = range_scope.sum(:credit).to_f

                next if debit.zero? && credit.zero?

                closing = balance_until(entries_scope, end_date)

                @user_summary[year] = {
                    expense_voucher_id: expense_voucher_id,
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

    def full_month_report(expense_voucher_id, entries_scope)
        @current_year = params[:year].presence&.to_i || Time.current.year
        @user_summary = {}

        (1..12).each do |month|
            start_date = Date.new(@current_year, month, 1).beginning_of_day
            end_date   = start_date.end_of_month.end_of_day

            range_scope = entries_scope.where(created_at: start_date..end_date)
            debit  = range_scope.sum(:debit).to_f
            credit = range_scope.sum(:credit).to_f

            next if debit.zero? && credit.zero?

            closing = balance_until(entries_scope, end_date)

            @user_summary[month] = {
                expense_voucher_id: expense_voucher_id,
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

    def full_monthly_report(expense_voucher_id, entries_scope)
        @current_year  = params[:year].presence&.to_i  || Time.current.year
        @current_month = params[:month].presence&.to_i || Time.current.month
        @user_summary  = {}

        start_of_month = Date.new(@current_year, @current_month, 1)
        end_of_month   = start_of_month.end_of_month

        (1..end_of_month.day).each do |day|
            date  = Date.new(@current_year, @current_month, day)
            range = date.beginning_of_day..date.end_of_day

            range_scope = entries_scope.where(created_at: range)
            debit  = range_scope.sum(:debit).to_f
            credit = range_scope.sum(:credit).to_f

            next if debit.zero? && credit.zero?

            closing = balance_until(entries_scope, range.end)

            @user_summary[day] = {
                expense_voucher_id: expense_voucher_id,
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

    def full_day_report(expense_voucher_id, entries_scope)
        @current_year  = params[:year].presence&.to_i  || Time.current.year
        @current_month = params[:month].presence&.to_i || Time.current.month
        @current_day   = params[:day].presence&.to_i   || Time.current.day
        @user_summary  = {}

        date  = Date.new(@current_year, @current_month, @current_day)
        range = date.beginning_of_day..date.end_of_day

        range_scope = entries_scope.where(created_at: range)
        debit  = range_scope.sum(:debit).to_f
        credit = range_scope.sum(:credit).to_f
        movement = credit - debit
        closing_balance = balance_until(entries_scope, range.end)

        @user_summary[date.strftime("%d %b %Y")] = {
            expense_voucher_id: expense_voucher_id,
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

    def set_expense_vouchers_sums(*collections)
        ids = collections.compact.flat_map { |collection| Array(collection).map(&:id) }.uniq
        @expense_vouchers_sums = {}
        return if ids.blank?

        totals = ExpenseEntryVoucher.with_deleted
                    .where(expense_voucher_id: ids)
                    .group(:expense_voucher_id)
                    .pluck(
                        :expense_voucher_id,
                        Arel.sql('COALESCE(SUM(credit), 0)'),
                        Arel.sql('COALESCE(SUM(debit), 0)')
                    )

        @expense_vouchers_sums = totals.each_with_object({}) do |(id, credit, debit), acc|
            acc[id] = {
                total_credit: credit.to_f,
                total_debit:  debit.to_f,
                total_balance: credit.to_f - debit.to_f
            }
        end
    end

    def calculate_table_totals(records)
        totals = { credit: 0.0, debit: 0.0, balance: 0.0 }
        return totals if @expense_vouchers_sums.blank?

        Array(records).each do |record|
            sums = @expense_vouchers_sums[record.id]
            next if sums.blank?

            totals[:credit]  += sums[:total_credit].to_f
            totals[:debit]   += sums[:total_debit].to_f
            totals[:balance] += sums[:total_balance].to_f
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
        @table_name = 'expense_vouchers'
        @object_name = 'expense_voucher'
        @model_name = 'ExpenseVoucher'
    end

    def set_all_expense_vouchers
        @all_expense_vouchers = ExpenseVoucher.order(created_at: :desc)
        @all_expense_vouchers = @all_expense_vouchers.where.not(id: @model_object.id) if defined?(@model_object) && @model_object&.id.present?
    end

    def set_expense_types
        @expense_types = ExpenseType.order(:title)
    end

    def new_edit_index
        @expense_types = ExpenseType.all
        @accounts = Account.all
        created_by_ids = current_user&.created_by_ids_list_to_view
        roles_mask = current_user&.allowed_to_view_roles_mask_for
        @users = User.where(roles_mask: roles_mask).where('company_type=? or created_by_id=?', current_user&.company_type,
                                                          created_by_ids)
    end

    # Never trust parameters from the scary internet, only allow the white list through.
    def model_object_params
        params.require(@object_name).permit(:amount, :comment, :expense_type_id, :created_at, :code,
                                            expense_entry_vouchers_attributes: %i[id expense_id amount comment
                                                                                  status expense_type_id credit debit _destroy],
                                            follow_ups_attributes: %i[id reminder_type task_type task_type_id priority created_by
                                                                      assigned_to_id date comment followable_id
                                                                      followable_type])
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