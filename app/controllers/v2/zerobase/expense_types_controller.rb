# frozen_string_literal: true

# Cities Controller
class V2::Zerobase::ExpenseTypesController < ApplicationController
    include PdfCsvGeneralMethod
    include CrmIndexTabs
    helper V2::Zerobase::ExpenseTypesHelper

    before_action :check_access
    before_action :set_per_page_pagination, only: %i[index]
    before_action :set_basic_data
    before_action :set_model_object, only: %i[show edit update destroy update_balance]
    before_action :set_all_expense_types, only: %i[new edit create update]

    # One tab per request. See CrmIndexTabs: params[:tab] picks which loader
    # runs, so opening "All records" no longer also runs the archived query,
    # the templates and reports lookups, and two directory globs off disk.
    #
    # Exports are handled before the dispatch because ?csv=/?pdf=/?export_data=
    # can arrive on any tab and each renders/sends a file of its own.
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

        entries_scope = ExpenseEntry.where(expense_type_id: @model_object.id)
        ordered_entries = entries_scope.order(created_at: :desc)

        total_credit = entries_scope.sum(:credit).to_f
        total_debit  = entries_scope.sum(:amount).to_f

        @entry_summary = {
            total_credit: total_credit,
            total_debit: total_debit,
            balance: total_credit - total_debit
        }

        @entries_total        = entries_scope.count
        @recent_transactions  = ordered_entries.limit(7)
        @entries_index_path   = expense_entries_path(q: { expense_type_id_eq: @model_object.id })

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
        @all_expense_types=@model_name.constantize.all
    end

    def edit
        @all_expense_types=@model_name.constantize.all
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

    private

    # ---- Index tabs (see CrmIndexTabs) --------------------------------------

    # Needed by every tab: the pickers the filter bars are built from, and the
    # two counts the tab strip itself prints in its pills.
    def load_tab_common
        model = @model_name.constantize

        @expense_types              = model.all
        @options_for_select         = model.all
        @options_for_archive_select = model.only_deleted

        @q       = model.ransack(params[:q])
        @deleted = model.only_deleted.ransack(params[:d], search_key: :d)

        @q.sorts       = 'id asc' if @q.sorts.empty? && @q.result.any?
        @deleted.sorts = 'id asc' if @deleted.sorts.empty? && @deleted.result.any?

        @model_listing_total = @q.result.count
        @deleted_total       = @deleted.result.count
    end

    def load_records_tab
        @model_listing = @q.result.page(params[:page]).per(@custom_pagination)
        # set_account_sums takes both listings; the archived one is empty here,
        # which is what keeps this tab off the deleted query entirely.
        set_account_sums(@model_listing, @model_name.constantize.none)
        @table_totals = calculate_table_totals(@model_listing)
    end

    def load_archived_tab
        @deleted_data = @deleted.result.page(params[:page]).per(@custom_pagination)
        set_account_sums(@model_name.constantize.none, @deleted_data)
        # The archived tab lists the same columns and so gets the same footer;
        # without this it was the one listing tab with no totals row.
        @deleted_totals = calculate_table_totals(@deleted_data)
    end

    def load_tree_tab
        model = @model_name.constantize

        raw_totals = model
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

    # The Import / Export pane lists what has already been generated, which
    # means two directory globs — worth doing only when that pane is the one
    # being asked for.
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

    # ?csv= / ?pdf= / ?email= / ?export_data= can arrive on any tab, and each
    # renders or sends a file rather than the page.
    def handle_index_exports
        return unless request[:csv].present? || params[:pdf].present? ||
                      params[:email].present? || params[:export_data].present?

        # The export templates iterate @model_listing / @expense_types, so the
        # listing has to exist whichever tab the export was triggered from.
        load_tab_common_once
        @model_listing ||= @q.result.page(params[:page]).per(@custom_pagination)

        download_csv_file(table_name: @table_name, method_name: 'index', controller_name: "#{@table_name}_controller") if request[:csv].present?
        download_pdf_file(table_name: @table_name, method_name: 'index', controller_name: "#{@table_name}_controller") if params[:pdf].present?
        send_email_file if params[:email].present?
        export_file if params[:export_data].present?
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
        scope.sum(:credit).to_f - scope.sum(:amount).to_f
    end

    def balance_until(entries_scope, time)
        return 0.0 if time.blank?

        scope = entries_scope.where('created_at <= ?', time)
        scope.sum(:credit).to_f - scope.sum(:amount).to_f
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
                debit  = range_scope.sum(:amount).to_f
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
            debit  = range_scope.sum(:amount).to_f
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
            debit  = range_scope.sum(:amount).to_f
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
        debit  = range_scope.sum(:amount).to_f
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
        sorted_types = root_expense_types.sort_by { |type| type.children.count }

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
        @table_name = 'expense_types'
        @object_name = 'expense_type'
        @model_name = 'ExpenseType'
    end

    def set_all_expense_types
        @all_expense_types = ExpenseType.order(:title)
        @all_expense_types = @all_expense_types.where.not(id: @model_object.id) if defined?(@model_object) && @model_object&.id.present?
    end

    # Never trust parameters from the scary internet, only allow the white list through.
    def model_object_params
        params.require(@object_name).permit(:title, :comment, :code, :parent_id, child_ids: [])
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