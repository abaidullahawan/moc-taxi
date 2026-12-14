# frozen_string_literal: true

# UserTypes Controller
class V2::Zerobase::PaymentsController < ApplicationController
    include PdfCsvGeneralMethod
    include V2::Pos::CitiesHelper
    include DuplicatesTransfer

    before_action :check_access
    before_action :set_per_page_pagination, only: %i[index only_credit only_debit]
    before_action :set_basic_data
    before_action :set_model_object, only: %i[show edit update destroy update_balance]
    # One saved before the user's history limit is refused (HistoryAccess).
    before_action :ensure_history_access, only: %i[show edit update destroy update_balance]
    before_action :refuse_bill_payment_change, only: %i[edit update destroy]
    before_action :set_accounts_data, only: %i[edit new index transfer only_credit only_debit]
    before_action :set_filters, only: %i[index only_credit only_debit]
    before_action :prepare_pdf_export, only: %i[index only_credit only_debit], if: -> { params[:pdf].present? }
    before_action :load_follow_up_users, only: %i[new edit create update]

    require 'tempfile'
    require 'csv'
    # GET /user_types
    # GET /user_types.json
    def index
        # Export PDF of the rows ticked on the list (?list_report=bulk&ids=):
        # each payment's voucher, one per page, as the sales list prints its
        # invoices. Before the totals below, which it does not need.
        return render_payment_vouchers if params[:list_report].to_s == 'bulk'

        @options_for_archive_select = @model_name.constantize.only_deleted

        deleted_params = prepare_deleted_search_params
        @deleted = payment_list_scope(@model_name.constantize.only_deleted, deleted_params).ransack(deleted_params)
        # Default sorting if none provided
        @q.sorts = 'id desc' if @q.sorts.empty? && @q.result.any?
        @deleted.sorts = 'id desc' if @deleted.sorts.empty? && @deleted.result.any?

        # Paginated item types result
        full_active = @q.result
        full_deleted = @deleted.result
        @model_listing = full_active.page(params[:page]).per(@custom_pagination)
        @deleted_data = full_deleted.page(params[:page]).per(@custom_pagination)

        assign_payment_page_and_grand_totals!(full_active, @model_listing,
                                              prefix: '')
        assign_payment_page_and_grand_totals!(full_deleted, @deleted_data,
                                              prefix: '_deleted')

        acc_ids = params.dig(:q, :account_id_in)
        acc_date = history_from(params.dig(:q, :created_at_gteq))
        if acc_ids.present? && acc_date.present? && @model_listing.blank?
            @total_b = previous_payment_balance_for_accounts(account_ids: acc_ids, before: acc_date)
        end

        deleted_acc_ids = params.dig(:d, :account_id_in)
        deleted_acc_date = history_from(params.dig(:d, :deleted_at_gteq).presence || params.dig(:d, :created_at_gteq))
        if deleted_acc_ids.present? && deleted_acc_date.present? && @deleted_data.blank?
            @deleted_total_b = previous_payment_balance_for_accounts(
                account_ids: deleted_acc_ids,
                before: deleted_acc_date,
                scope: @model_name.constantize.only_deleted,
                reference_column: :deleted_at
            )
        end

        # The account's balance carried in from before the user's history
        # limit (the stored running balance of its last earlier payment).
        if history_floor && acc_ids.present?
            @history_brought_forward = previous_payment_balance_for_accounts(account_ids: acc_ids, before: history_floor)
        end

        # Fetch templates for CSV and PDF
        @csv_templates = CsvTemplate.where(table_name: @table_name)
        @pdf_templates = PdfTemplate.where(table_name: @table_name)

        @reports = Report.where(report_model: @table_name)
        
        @deleted_total=@deleted.result.count
        @model_listing_total=@q.result.count

        @credit_only_total = @q.result.where.not(credit: 0).count
        @debit_only_total  = @q.result.where.not(debit: 0).count


        # A report from the Download report menu may filter the rows
        # (payment_report_scope). The export services read @q.result; going
        # through @sorted_data instead, a filter that matched nothing would
        # export the whole list (they take it only when present?).
        if (params[:csv].present? || params[:pdf].present?) && (report_scope = payment_report_scope(@q.result))
            @q = report_scope.ransack
        end

        # Handle downloads and exports
        download_csv_file(table_name: @table_name, method_name: 'index', controller_name: "#{@table_name}_controller") if request[:csv].present?
        download_payments_index_pdf! if params[:pdf].present?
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




    # GET /user_types/1
    # GET /user_types/1.json
    # GET /user_types/1
    def show
        @versions = PaperTrail::Version
            .where(item_type: @model_name, item_id: @model_object.id)
            .order(created_at: :desc)
            .limit(20)

        user_ids = @versions.pluck(:whodunnit).uniq.compact
        users = User.where(id: user_ids).pluck(:id, :name)
        @user_list = users.to_h
    end

    # ?duplicate=true&id=: filled from that transfer (DuplicatesTransfer).
    def transfer
        @model_object = transfer_form_object(side: :account_id)
    end
    
    # GET /user_types/new
    def new
        @model_object = @model_name.constantize.new
    end

    # GET /user_types/1/edit
    def edit       
    end

    # POST /user_types
    # POST /user_types.json
    def create
        @pos_setting = PosSetting.last
        @model_object = @model_name.constantize.new(model_object_params).request_voucher_code
        @model_object.status = ''
        create_payment_debit if model_object_params[:status].present?
        handle_max_credit_debit_settings
        respond_to do |format|
        if @model_object.save
            AccountPaymentJob.perform_later(current_user.superAdmin.company_type, @model_object.account_id)
            format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.underscore.humanize} was successfully created." }
            format.json { render :show, status: :created, location: @model_object }
        else
            format.html { render :new }
            format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_path"), alert: @model_object.errors.full_messages.join(", ") }
        end
        end
    end

    # PATCH/PUT /user_types/1
    # PATCH/PUT /user_types/1.json
    def update
        begin
            ActiveRecord::Base.transaction do
                # Update main payment first
                @model_object.update!(model_object_params)

                # Find linked payment (either transfer or reverse_transfer)
                linked_payment = @model_object.transfer || @model_object.reverse_transfer

                if linked_payment.present?
                    linked_payment.update!(debit: @model_object.credit, credit: @model_object.debit)
                    
                    linked_payment.update!(
                    comment: "Linked update from payment ##{@model_object.id} (#{@model_object.credit || @model_object.debit})"
                    )
                end
            end

            AccountPaymentJob.perform_later(current_user.superAdmin.company_type,@model_object.account_id)


            respond_to do |format|
                flash.now[:notice] = "#{@model_name.underscore.humanize} was successfully updated."
                format.html do
                    redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"),
                                notice: flash.now[:notice]
                end
                format.json { render :show, status: :ok, location: @model_object }
            end

        rescue ActiveRecord::RecordInvalid => e
            respond_to do |format|
            flash.now[:alert] = e.record.errors.full_messages.join(", ")
            format.js { render :update_error }
            format.html { redirect_back fallback_location: root_path, alert: flash.now[:alert] }
            end
        end
    end



    # DELETE /user_types/1
    # DELETE /user_types/1.json
    def destroy
        begin
            ActiveRecord::Base.transaction do
                # Find the main payment
                @model_object.destroy! unless @model_object.deleted?
                # Destroy the linked transfer if present
                if @model_object.transfer.present? && !@model_object.transfer.destroyed?
                    @model_object.transfer.destroy!
                elsif @model_object.reverse_transfer.present? && !@model_object.reverse_transfer.destroyed?
                    @model_object.reverse_transfer.destroy!
                end
            end

            AccountPaymentJob.perform_later(current_user.superAdmin.company_type,@model_object.account_id)


            respond_to do |format|
            flash.now[:notice] = "#{@model_name.underscore.humanize} was successfully Deleted."
            format.js
            format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.underscore.humanize} was successfully Deleted." }
            end
        rescue ActiveRecord::RecordInvalid => e
            respond_to do |format|
            flash.now[:alert] = e.message
            format.js { render :update_error }
            format.html { redirect_back fallback_location: root_path, alert: e.message }
            end
        end
    end
  

    def restore
        @model_object = @model_name.constantize.only_deleted.find(params[:id])
        return refuse_history_access unless history_visible?(@model_object)

        ActiveRecord::Base.transaction do
            @model_object.restore

            # Restore linked payment if it exists and is deleted
            if @model_object.transfer.present? && @model_object.transfer.deleted?
            @model_object.transfer.restore
            elsif @model_object.reverse_transfer.present? && @model_object.reverse_transfer.deleted?
            @model_object.reverse_transfer.restore
            end
        end

        respond_to do |format|
            flash.now[:notice] = "#{@model_name.underscore.humanize} was successfully Restored."
            format.js
            format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.underscore.humanize} was successfully Restored." }
        end
    end


    def really_destroy
        @model_object = @model_name.constantize.only_deleted.find(params[:id])
        return refuse_history_access unless history_visible?(@model_object)
        @model_object.really_destroy!

        respond_to do |format|
            flash.now[:notice] = "#{@model_name.underscore.humanize} was deleted permanently."
            format.js
            format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.underscore.humanize} was deleted permanently." }
            format.json { render :show, status: :ok, location: @model_object }
        end
    end  

    # A payment's balance is its account's balance just after it, so the
    # account's running balances are worked out again
    # (Account#recalculate_running_balances!). This used to store the row's own
    # credit less debit: a payment of 0 then read a balance of 0.
    def update_balance
        account = @model_object.account
        if account
            account.recalculate_running_balances!
            @updated_balance = @model_object.reload.amount.to_f
        else
            @updated_balance = @model_object.credit.to_f - @model_object.debit.to_f
            @model_object.update(amount: @updated_balance)
        end

        render json: { updated_balance: @updated_balance }
    end

    def only_credit
        full_credit = @q.result(distinct: true).where('credit > 0')
        @model_listing = full_credit.page(params[:page]).per(@custom_pagination)

        assign_payment_page_and_grand_totals!(full_credit, @model_listing, prefix: '')
        @only_credit_scope_total = full_credit.count

        acc_ids = params.dig(:q, :account_id_in)
        acc_date = history_from(params.dig(:q, :created_at_gteq))
        @total_b = previous_payment_balance_for_accounts(account_ids: acc_ids, before: acc_date) if acc_ids.present? && acc_date.present?

        @reports = Report.where(report_model: @table_name)
        
        
        download_csv_file(table_name: @table_name, method_name: 'index', controller_name: "#{@table_name}_controller") if request[:csv].present?
        download_payments_index_pdf! if params[:pdf].present?
        
        respond_to do |format|
            format.js
        end
    end

    def only_debit
        full_debit = @q.result(distinct: true).where('debit > 0')
        @model_listing = full_debit.page(params[:page]).per(@custom_pagination)

        assign_payment_page_and_grand_totals!(full_debit, @model_listing, prefix: '')
        @only_debit_scope_total = full_debit.count

        acc_ids = params.dig(:q, :account_id_in)
        acc_date = history_from(params.dig(:q, :created_at_gteq))
        @total_b = previous_payment_balance_for_accounts(account_ids: acc_ids, before: acc_date) if acc_ids.present? && acc_date.present?

        @reports = Report.where(report_model: @table_name)

        
        download_csv_file(table_name: @table_name, method_name: 'index', controller_name: "#{@table_name}_controller") if request[:csv].present?
        download_payments_index_pdf! if params[:pdf].present?

        respond_to do |format|
            format.js
        end
    end

    

    private

    def payment_debit_credit_net(rel)
        return [0.0, 0.0, 0.0] unless rel

        d = rel.sum(Arel.sql('COALESCE(debit, 0)')).to_f
        c = rel.sum(Arel.sql('COALESCE(credit, 0)')).to_f
        [d, c, c - d]
    end

    # Sets @sum_debit, @sum_credit, @mean_sum (page) and @grand_sum_debit, @grand_sum_credit, @grand_mean_sum (all matching rows).
    # With prefix: "_deleted" sets @sum_debit_deleted, @grand_mean_sum_deleted, etc.
    def assign_payment_page_and_grand_totals!(full_scope, paginated_scope, prefix: '')
        suffix = prefix.to_s
        page_ids = paginated_scope.ids
        debit_p, credit_p, net_p =
            if page_ids.empty?
                [0.0, 0.0, 0.0]
            else
                payment_debit_credit_net(full_scope.where(id: page_ids))
            end

        debit_g, credit_g, net_g = payment_debit_credit_net(full_scope)

        instance_variable_set("@sum_debit#{suffix}", debit_p)
        instance_variable_set("@sum_credit#{suffix}", credit_p)
        instance_variable_set("@mean_sum#{suffix}", net_p)
        instance_variable_set("@grand_sum_debit#{suffix}", debit_g)
        instance_variable_set("@grand_sum_credit#{suffix}", credit_g)
        instance_variable_set("@grand_mean_sum#{suffix}", net_g)
    end

    # The payments reports seeded with an extra_json "variant"
    # (db/seed/pos/reports_seed.rb), as the ledger books' are. nil for the
    # default report, any other report and no report: the list as it is.
    def payment_report_scope(rel)
        report = Report.find_by(id: params[:report]) if params[:report].present?
        return unless report&.report_model == @table_name

        extra = report.extra_json.is_a?(Hash) ? report.extra_json.with_indifferent_access : {}
        case extra[:variant].to_s
        when 'credit_only' then rel.where('payments.credit > 0')
        when 'debit_only' then rel.where('payments.debit > 0')
        when 'short_comment' then rel.where.not(comment: [nil, ''])
        end
    end

    # The ticked payments of the list (its filters come along, so a ticked row
    # on a Sale / Purchase account statement is still in @q), in the list's
    # order, each as a voucher (bulk_vouchers). No ids would be every payment.
    def render_payment_vouchers
        unless check_can_download_pdf(@module_permission)
            return redirect_back fallback_location: flattened_payments_path, alert: 'You are not allowed to download PDFs here.'
        end
        if ExportSelection.ids(params).empty?
            return redirect_back fallback_location: flattened_payments_path, alert: 'Please select some payments first.'
        end

        @q.sorts = 'id desc' if @q.sorts.empty?
        @payments_pdf = ExportSelection.narrow(@q.result, params).preload(:account, transfer: :account, reverse_transfer: :account)
        # Payment#counterparty reads the source; preloading a polymorphic
        # raises when a row names a type with no model (prepare_pdf_export).
        if @payments_pdf.reorder(nil).distinct.pluck(:paymentable_type).compact.all?(&:safe_constantize)
            @payments_pdf = @payments_pdf.preload(paymentable: %i[sys_user staff expense_type])
        end

        # Named after the vouchers' dates, unless the list was filtered on
        # dates: BackgroundPdf#background_pdf_name adds that range itself.
        name = 'Payment vouchers'
        if @start_date.blank? && @end_date.blank?
            from, to = @payments_pdf.load.filter_map { |payment| (payment.transaction_at || payment.created_at)&.to_date }
                                    .minmax.map { |date| date&.strftime('%d-%m-%Y') }
            name = "#{name} #{from == to ? from : "#{from} to #{to}"}" if from
        end

        render pdf: name, template: 'v2/zerobase/payments/bulk_vouchers', formats: [:pdf], layout: false,
               page_size: 'A4',
               margin: { top: @pos_setting&.pdf_margin_top.to_f, bottom: @pos_setting&.pdf_margin_bottom.to_f,
                         left: @pos_setting&.pdf_margin_left.to_f, right: @pos_setting&.pdf_margin_right.to_f },
               encoding: 'UTF-8',
               show_as_html: params[:debug].present?
    end

    def previous_payment_balance_for_accounts(account_ids:, before:, scope: nil, reference_column: :created_at)
        return nil if account_ids.blank? || before.blank?

        col = %w[created_at deleted_at].include?(reference_column.to_s) ? reference_column.to_s : 'created_at'

        base = scope || @model_name.constantize.where(max_credit: nil, max_debit: nil)
        base.where("#{col} < ?", before)
            .where(account_id: account_ids)
            .order(col.to_sym => :asc, id: :asc)
            .last&.amount.to_f
    end

    # The list PDF lists each bill's items (Payment#bill_summary) only up to
    # this many rows: they cost queries a row, and a sale-heavy list runs to
    # tens of thousands.
    BILL_ITEMS_MAX_ROWS = 5_000

    # Use callbacks to share common setup or constraints between actions.
    # The list PDF says where each payment came from or went to (Payment#counterparty,
    # #note), so it preloads what those read: a 38k-row list would otherwise
    # run several queries a row in the export job. It is laid out as the old
    # "Payments by Opening Balance" PDF, which also prints the filter's dates.
    PAYMENTS_PDF_DEFAULT_TITLE = 'Payments Pdf for index'
    PAYMENTS_PDF_OPENING_TITLE = 'Payments Pdf for index (Opening Balance)'
    PAYMENTS_PDF_LAYOUT_OPENING = 'opening_balance'

    private_constant :PAYMENTS_PDF_DEFAULT_TITLE, :PAYMENTS_PDF_OPENING_TITLE, :PAYMENTS_PDF_LAYOUT_OPENING

    def payments_opening_balance_pdf?
        params[:pdf_layout].to_s == PAYMENTS_PDF_LAYOUT_OPENING
    end

    def payments_index_pdf_template
        title = payments_opening_balance_pdf? ? PAYMENTS_PDF_OPENING_TITLE : PAYMENTS_PDF_DEFAULT_TITLE
        PdfTemplate.find_by(table_name: @table_name, method_name: 'index', title: title)
    end

    def download_payments_index_pdf!
        record = payments_index_pdf_template
        @pdf_export_template_record = record
        download_pdf_file(
            table_name: @table_name,
            method_name: 'index',
            controller_name: "#{@table_name}_controller",
            template: record&.content
        )
    end

    def prepare_pdf_export
        methods = %i[account_title counterparty note]
        methods << :bill_summary if @q.result.count <= BILL_ITEMS_MAX_ROWS
        @pdf_export_as_json_options = { methods: methods }
        from = history_from(@start_date)
        @pdf_export_extras = { from: from.respond_to?(:strftime) ? from.to_date.iso8601 : from, to: @end_date }
        @pdf_export_preload = [:account]
        # Preloading a polymorphic raises when a row names a type with no model;
        # such a list loads its sources one by one instead.
        return unless Payment.distinct.pluck(:paymentable_type).compact.all?(&:safe_constantize)

        @pdf_export_preload << { paymentable: %i[sys_user staff expense_type] }
    end

    def set_model_object
        # with_deleted: acts_as_paranoid hides soft-deleted rows, so re-issuing a
        # DELETE for a row that is already gone raised RecordNotFound -> 404 ->
        # crm_scaffold.js fell back to a real form POST, whose html redirect stored a
        # session flash that then appeared on the next page load.
        @model_object = @model_name.constantize.with_deleted.find(params[:id])
    end

    def set_basic_data
        @table_name = 'payments'
        @object_name = 'payment'
        @model_name = 'Payment'
    end

    def set_accounts_data
        @accounts=Account.all
    end

    # Never trust parameters from the scary internet, only allow the white list through.
    def model_object_params
        params.require(@object_name).permit(:debit, :credit, :paymentable_id, :paymentable_type, :comment, :transaction_at,
                                    :account_id, :amount, :status, :created_at, :max_credit, :max_debit, images: [],
                                    follow_ups_attributes: %i[id reminder_type task_type task_type_id priority created_by
                                                              assigned_to_id date comment followable_id followable_type _destroy])
    end

    def load_follow_up_users
        created_by_ids = current_user&.created_by_ids_list_to_view
        roles_mask     = current_user&.allowed_to_view_roles_mask_for
        @users = User.where(roles_mask: roles_mask)
                     .where('company_type=? or created_by_id=?', current_user&.company_type, created_by_ids)
    end

    def export_file
        export_data("#{@model_name}")
    end

    # A bill booked to the Sale or Purchase account follows its voucher
    # (VoucherHeader#sync_bill_payment!); changed here, the two would disagree.
    def refuse_bill_payment_change
        return unless Account::BILL_ACCOUNT_IDS.include?(@model_object.account_id)

        bill_of = @model_object.paymentable.try(:code_or_number) || "##{@model_object.paymentable_id}"
        message = "This is the bill of #{@model_object.paymentable_type.to_s.titleize} #{bill_of}, " \
                  "booked to the #{@model_object.account&.title} account. Edit or delete the voucher instead."
        respond_to do |format|
            # No js error template here: a refused js request falls back to the
            # html one (crm_scaffold.js), which shows the alert.
            format.js { head :unprocessable_entity }
            format.html { redirect_back fallback_location: v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), alert: message }
            format.json { render json: { error: message }, status: :unprocessable_entity }
        end
    end

    def set_filters
        @account_ids = Account.where(id: current_user&.extra_settings.try(:[], 'account_ids'))
        # No default date window: the list opens on every payment, and a search
        # with the dates cleared covers all dates. It opened on "since last
        # Thursday" and put that back on any search left without dates, so the
        # dates could never be cleared.
        @start_date = nil
        @end_date = nil
        @filter_by_balance = params[:filter_by_balance] || 'account'

        search_params = params[:q].presence || params[:filters].presence

        if search_params.present?
            search_params = search_params.to_unsafe_h if search_params.respond_to?(:to_unsafe_h)
            search_params = search_params.deep_dup

            @title = search_params['account_title_cont'] || search_params[:account_title_cont]
            @start_date = search_params['created_at_gteq'].presence || search_params[:created_at_gteq].presence ||
                          search_params['from_date'].presence || search_params[:from_date].presence
            @end_date = search_params['created_at_lteq'].presence || search_params[:created_at_lteq].presence ||
                        search_params['to_date'].presence || search_params[:to_date].presence
            @transaction_type = search_params['transaction_type_eq'] || search_params[:transaction_type_eq] ||
                                search_params['paymentable_type_eq'] || search_params[:paymentable_type_eq]

            if @start_date.present? && search_params['created_at_gteq'].blank? && search_params[:created_at_gteq].blank?
                search_params['created_at_gteq'] = @start_date
            end
            if @end_date.present? && search_params['created_at_lteq'].blank? && search_params[:created_at_lteq].blank?
                search_params['created_at_lteq'] = @end_date
            end

            lte_raw = search_params['created_at_lteq'].presence || search_params[:created_at_lteq].presence
            if lte_raw.present?
                end_day = lte_raw.respond_to?(:to_date) ? lte_raw.to_date.end_of_day : Time.zone.parse(lte_raw.to_s).end_of_day
                search_params['created_at_lteq'] = end_day if search_params.key?('created_at_lteq')
                search_params[:created_at_lteq] = end_day if search_params.key?(:created_at_lteq)
                search_params['created_at_lteq'] ||= end_day
                search_params[:created_at_lteq] ||= end_day
            end

            scrub_payment_search_account_ids!(search_params)

            @q = payment_list_scope(@model_name.constantize.where(max_credit: nil, max_debit: nil), search_params).ransack(search_params)
        else
            @q = payment_list_scope(@model_name.constantize.where(max_credit: nil, max_debit: nil), params[:q]).ransack(params[:q])
        end
    end

    # The bills booked to the Sale and Purchase accounts (Account::BILL_ACCOUNTS)
    # are no money moving, so the lists leave them out -- unless the search is
    # for one of those accounts, which is how their statement is read.
    def payment_list_scope(scope, search_params)
        asked = %w[account_id_in account_id_eq].flat_map do |key|
            raw = search_params && (search_params[key.to_sym].presence || search_params[key].presence)
            raw = raw.values if raw.respond_to?(:values)
            Array(raw).map { |id| Integer(id.to_s, exception: false) }
        end.compact
        scope = (asked & Account::BILL_ACCOUNT_IDS).any? ? scope : scope.excluding_bill_accounts
        # Payments from the user's history limit on (HistoryAccess); each keeps
        # its stored running balance (amount).
        within_history_rows(scope)
    end

    def prepare_deleted_search_params
        return {} unless params[:d].present?

        h = params[:d].to_unsafe_h.deep_dup

        # Older archived searches used created_at; for soft-deleted rows the meaningful window is deleted_at.
        if h['deleted_at_gteq'].blank? && h[:deleted_at_gteq].blank?
            legacy_from = h.delete('created_at_gteq') || h.delete(:created_at_gteq)
            h['deleted_at_gteq'] = legacy_from if legacy_from.present?
        end
        if h['deleted_at_lteq'].blank? && h[:deleted_at_lteq].blank?
            legacy_to = h.delete('created_at_lteq') || h.delete(:created_at_lteq)
            h['deleted_at_lteq'] = legacy_to if legacy_to.present?
        end

        lte_raw = h['deleted_at_lteq'].presence || h[:deleted_at_lteq].presence
        if lte_raw.present?
            end_day = lte_raw.respond_to?(:to_date) ? lte_raw.to_date.end_of_day : Time.zone.parse(lte_raw.to_s).end_of_day
            h['deleted_at_lteq'] = end_day
            h[:deleted_at_lteq] = end_day
        end

        scrub_payment_search_account_ids!(h)
        h
    end

    def scrub_payment_search_account_ids!(search_params)
        raw = search_params[:account_id_in].presence || search_params['account_id_in'].presence
        return if raw.blank?

        arr = case raw
              when Array then raw
              when ActionController::Parameters then raw.values
              when Hash then raw.values
              else [raw]
              end

        ids = arr.map { |x| x.respond_to?(:presence) ? x.presence : x }.compact.map { |x| Integer(x) rescue nil }.compact.uniq
        if ids.empty?
            search_params.delete('account_id_in')
            search_params.delete(:account_id_in)
            return
        end

        search_params[:account_id_in] = ids
        search_params['account_id_in'] = ids
    end

    def create_payment_debit
        ActiveRecord::Base.transaction do
            @payment_debit = @model_name.constantize.new(model_object_params).request_voucher_code
            @payment_debit.account_id = @payment_debit.status
            @payment_debit.status = ''
            handle_max_debit_setting
            @payment_debit.credit = nil
            @payment_debit.save!

            @model_object.share_voucher_code(@payment_debit)
            @model_object.transfer = @payment_debit
            @model_object.comment = "#{@model_object.account.title} Received #{@model_object.credit} From #{@payment_debit.account.title} <br> #{@model_object.comment}"
            @model_object.save!

            @payment_debit.comment = "#{@payment_debit.account.title} Transfer #{@model_object.credit} To #{@model_object.account.title} <br> #{@model_object.comment}"
            @payment_debit.transfer = @model_object
            @payment_debit.save!
        end
    end


    def handle_max_debit_setting
        if @pos_setting&.extra_settings&.try(:[], 'max_credit_pay').present? || @pos_setting&.extra_settings&.try(:[], 'max_debit_pay').present?
        pos_debit_value = @pos_setting&.extra_settings&.fetch('max_debit_pay', 0).to_i
        if @model_object.credit.to_f >= pos_debit_value
            @payment_debit.max_debit = @model_object.credit
            @payment_debit.debit = 0
        else
            @payment_debit.debit = @model_object.credit
        end
        else
        @payment_debit.debit = @model_object.credit
        end
    end

    def handle_max_credit_debit_settings
        return unless @pos_setting&.extra_settings&.try(:[], 'max_credit_pay').present? || @pos_setting&.extra_settings&.try(:[], 'max_debit_pay').present?

        pos_credit_value = @pos_setting&.extra_settings&.fetch('max_credit_pay', 0).to_i
        pos_debit_value = @pos_setting&.extra_settings&.fetch('max_debit_pay', 0).to_i

        @model_object.max_credit = @model_object.credit if @model_object.credit.to_i >= pos_credit_value
        @model_object.max_debit = @model_object.debit if @model_object.debit.to_i >= pos_debit_value

        @model_object.credit = 0 if @model_object.credit.to_i >= pos_credit_value
        @model_object.debit = 0 if @model_object.debit.to_i >= pos_debit_value
    end
end