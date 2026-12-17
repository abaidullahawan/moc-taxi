# frozen_string_literal: true

# UserTypes Controller
class V2::Zerobase::StaffLedgerBooksController < ApplicationController
    include PdfCsvGeneralMethod
    include TrialBalanceTab
    include DuplicatesTransfer

    before_action :check_access
    before_action :set_per_page_pagination, only: %i[index trial_balance]
    before_action :set_basic_data
    before_action :set_model_object, only: %i[show edit update destroy update_balance create_payment]
    before_action :set_accounts_data, only: %i[edit new index transfer only_credit only_debit trial_balance]
    before_action :set_filters, only: %i[index only_credit only_debit trial_balance]
    before_action :load_follow_up_users, only: %i[new edit create update]

    require 'tempfile'
    require 'csv'

    # What a listed row or exported row reads: the staff name, the account, and
    # the salary or salary detail whose comment and cashier account the Summary
    # cell shows (summary_cell, the PDF template's Comment cell).
    ROW_PRELOAD = [:staff, :account, :salary_detail, { salary: :account }].freeze

    # GET /user_types
    # GET /user_types.json
    def index
        if params[:ledgerExport].present?
            export_data_user('SysUser')
            return
        end

        if params[:pdf].present?
            download_staff_ledger_index_pdf!
            return
        end

        @csv_templates = CsvTemplate.where(table_name: @table_name)
        @pdf_templates = PdfTemplate.where(table_name: @table_name)
        @reports = Report.where(report_model: @table_name)

        @options_for_archive_select = @model_name.constantize.only_deleted

        @deleted = @model_name.constantize.only_deleted.ransack(params[:d], search_key: :d)
        # Default sorting if none provided
        @q.sorts = 'id desc' if @q.sorts.empty? && @q.result.any?
        @deleted.sorts = 'id desc' if @deleted.sorts.empty? && @deleted.result.any?

        # Match legacy ledger_books_controller: no distinct on Ransack result (same SUM semantics as v1)
        listing_base = @q.result
        deleted_base = @deleted.result

        @model_listing = listing_base.preload(ROW_PRELOAD).page(params[:page]).per(@custom_pagination)
        @deleted_data = deleted_base.preload(ROW_PRELOAD).page(params[:page]).per(@custom_pagination)

        sys_id = params.dig(:q, :staff_id_eq)
        sys_date = params.dig(:q, :created_at_gteq)
        deleted_sys_id = params.dig(:d, :staff_id_eq)
        deleted_sys_date = params.dig(:d, :created_at_gteq)

        if sys_id.present? && sys_date.present? && @model_listing.blank?
            @total_b = previous_balance_for_scope(
                scope: @model_name.constantize.where(max_credit: nil, max_debit: nil),
                sys_date: sys_date,
                sys_id: sys_id
            )
        end

        if deleted_sys_id.present? && deleted_sys_date.present? && @deleted_data.blank?
            @deleted_total_b = previous_balance_for_scope(
                scope: @model_name.constantize.only_deleted,
                sys_date: deleted_sys_date,
                sys_id: deleted_sys_id
            )
        end

        assign_ledger_page_and_grand_totals!(listing_base, @model_listing, prefix: '')
        assign_ledger_page_and_grand_totals!(deleted_base, @deleted_data, prefix: '_deleted')

        @model_listing_total = listing_base.count
        @deleted_total = deleted_base.count

        @credit_only_total = listing_base.where.not(credit: 0).count
        @debit_only_total  = listing_base.where.not(debit: 0).count


        # Handle downloads and exports
        if request[:csv].present?
            prepare_ledger_list_export!
            download_csv_file(table_name: @table_name, method_name: ledger_csv_export_method_name,
                              controller_name: "#{@table_name}_controller")
        end
        send_email_file if params[:email].present?
        export_file if params[:export_data].present?  
        @company_type = super_admin_company_name
        pdf_paths = export_file_paths(:pdf, "#{@table_name}_controller")
        csv_paths = export_file_paths(:csv, "#{@table_name}_controller")

        @all_files = (pdf_paths + csv_paths)
        .sort_by { |path| File.mtime(path) }
        .reverse
        .map { |path| File.basename(path) }

        @model_listing ||= @q.result.page(params[:page]).per(@custom_pagination)
        @deleted_data ||= @deleted.result.page(params[:page]).per(@custom_pagination)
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
        @model_object = transfer_form_object(side: :staff_id, shared: %i[account_id])
    end
    
    # GET /user_types/new
    def new
        prepare_ledger_book_form_collections
        @model_object = @model_name.constantize.new(model_object_params_for_new)
    end

    # GET /user_types/1/edit
    def edit       
    end

    # POST /user_types
    # POST /user_types.json
    def create
        @pos_setting = PosSetting.last
        p = model_object_params
        @ledger_book_debit = nil
        @model_object = @model_name.constantize.new(p).request_voucher_code

        if p[:status].present?
            # `status` (the FROM staff) is cleared below before either row is
            # saved, so the model's transfer_parties_differ never saw it on save.
            # Check the two sides here, before anything is written.
            @model_object.transfer_parties_differ
            return render_transfer_form_again(@model_object.errors) if @model_object.errors.any?

            @ledger_book_debit = @model_name.constantize.new(p).request_voucher_code
            @ledger_book_debit.staff_id = @ledger_book_debit.status
            @ledger_book_debit.credit = nil
            if ledger_counterpart_max_rules_active?
                threshold = ledger_counter_debit_threshold_for_compare
                if threshold < @model_object.credit.to_f
                    @ledger_book_debit.max_debit = @model_object.credit
                    @ledger_book_debit.debit = 0
                else
                    @ledger_book_debit.debit = @model_object.credit
                end
            else
                @ledger_book_debit.debit = @model_object.credit
            end
            @ledger_book_debit.comment =
                "#{@ledger_book_debit.staff.name} Transfer #{@model_object.credit} To #{@model_object.staff.name} | #{@model_object.comment}"
            @model_object.comment =
                "#{@model_object.staff.name} Received #{@model_object.credit} From #{@ledger_book_debit.staff.name} | #{@model_object.comment}"

            balance_debit = ledger_balance_before_new_entry(p[:status]) +
                            @ledger_book_debit.credit.to_f - @ledger_book_debit.debit.to_f

            @ledger_book_debit.balance = balance_debit unless @ledger_book_debit.max_credit.present? || @ledger_book_debit.max_debit.present?

            # Its account payment is booked on save by
            # StaffLedgerBook#modify_account_balance, as for every staff row.
            # (ledger_books books it here by hand, as LedgerBook has no such
            # callback; StaffLedgerBook has one payment, not many.)
            @ledger_book_debit.status = ''
        else
            @model_object.comment =
                "#{p[:comment]} || #{p['created_at(3i)']}/#{p['created_at(2i)']}/#{p['created_at(1i)']}"
        end

        apply_main_ledger_max_thresholds!

        balance = ledger_balance_before_new_entry(p[:staff_id]) +
                  @model_object.credit.to_f - @model_object.debit.to_f
        @model_object.status = ''
        @model_object.balance = balance unless @model_object.max_credit.present? || @model_object.max_debit.present?

        # Both sides of a transfer or neither: the FROM row used to be saved on
        # its own first, so a TO row that failed left half a transfer behind.
        saved = ActiveRecord::Base.transaction do
            if @ledger_book_debit && !@ledger_book_debit.save
                @model_object.errors.merge!(@ledger_book_debit.errors)
                raise ActiveRecord::Rollback
            end
            @model_object.share_voucher_code(@ledger_book_debit) if @ledger_book_debit
            raise ActiveRecord::Rollback unless @model_object.save

            if @ledger_book_debit
                @ledger_book_debit.update!(transfer_entry_id: @model_object.id)
                @model_object.update!(transfer_entry_id: @ledger_book_debit.id)
            end
            true
        end
        return render_transfer_form_again(@model_object.errors) if !saved && @ledger_book_debit

        respond_to do |format|
            if saved
                StaffLedgerBook.recalculate_running_balances_for_staff!(@model_object.staff_id)
                StaffLedgerBook.recalculate_running_balances_for_staff!(p[:status]) if p[:status].present?
                @phone = @model_object.staff&.contact&.phone_with_comma
                if @pos_setting.sms_templates.present? && @phone.present?
                    if @pos_setting.sms_templates['staff_new_ledger_credit'].present? && @model_object.credit.to_f > 0
                        send_sms(
                            @model_object.staff&.contact&.phone_with_comma,
                            @pos_setting.sms_templates['staff_new_ledger_credit'], '', ''
                        )
                    end
                    if @pos_setting.sms_templates['staff_new_ledger_debit'].present? && @model_object.debit.to_f > 0
                        send_sms(
                            @model_object.staff&.contact&.phone_with_comma,
                            @pos_setting.sms_templates['staff_new_ledger_debit'], '', ''
                        )
                    end
                end

                if params[:commit].to_s == 'Save with Print'
                    request.format = :pdf
                    @ledger_book = @model_object
                    @ledger_receipt_return_url = send("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_path")
                    format.pdf do
                        render pdf: 'Sale-Order',
                               template: v2_ledger_book_receipt_pdf_template,
                               layout: 'pdf.html',
                               page_size: 'A8',
                               margin_top: '0',
                               margin_right: '0',
                               margin_bottom: '0',
                               margin_left: '0',
                               encoding: 'UTF-8',
                               show_as_html: true
                    end
                else
                    notice = "#{@model_name.underscore.humanize} was successfully created."
                    ledger_index_path = send("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_path")
                    after_create_path = get_request_referrer
                    after_create_path = ledger_index_path if after_create_path.blank?
                    if @pos_setting_sys_type == 'mobileshop'
                        format.html { redirect_to send("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: notice }
                    else
                        format.html { redirect_to after_create_path, notice: notice }
                    end
                    format.json { render :show, status: :created, location: @model_object }
                end
            else
                prepare_ledger_book_form_collections
                format.html { render :new }
                format.json { render json: @model_object.errors, status: :unprocessable_entity }
            end
        end
    end

    # PATCH/PUT /user_types/1
    # PATCH/PUT /user_types/1.json
    def update
        begin
            user_ids_to_recalculate = [@model_object.staff_id]
            linked_before = @model_object.transfer_entry || @model_object.inverse_transfer_entry
            user_ids_to_recalculate << linked_before.staff_id if linked_before

            ActiveRecord::Base.transaction do
                # Update main payment first
                @model_object.update!(model_object_params)
                @model_object.update_account_balance

                # Find linked payment (either transfer or reverse_transfer)
                linked_payment = @model_object.transfer_entry || @model_object.inverse_transfer_entry

                if linked_payment.present?
                    linked_payment.update!(debit: @model_object.credit, credit: @model_object.debit)
                    
                    linked_payment.update!(
                    comment: "Linked update from payment ##{@model_object.id} (#{@model_object.credit || @model_object.debit})"
                    )
                end
            end

            @model_object.reload
            linked_after = @model_object.transfer_entry || @model_object.inverse_transfer_entry
            (user_ids_to_recalculate + [@model_object.staff_id] + [linked_after&.staff_id]).compact.uniq.each do |uid|
                StaffLedgerBook.recalculate_running_balances_for_staff!(uid)
            end

            UserLedgerBookJob.perform_later(current_user.superAdmin.company_type, @model_object.staff_id)
            AccountPaymentJob.perform_later(current_user.superAdmin.company_type, @model_object.account_id)

            respond_to do |format|
                flash.now[:notice] = "#{@model_name.underscore.humanize} was successfully updated."
                format.html do
                    redirect_to send("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"),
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
        @staff = @model_object.staff
        @account = @model_object.account
        begin
            ActiveRecord::Base.transaction do
                @model_object.destroy! unless @model_object.deleted?
            end

            UserLedgerBookJob.perform_later(current_user.superAdmin.company_type, @staff&.id)
            AccountPaymentJob.perform_later(current_user.superAdmin.company_type, @account&.id)

            respond_to do |format|
            flash.now[:notice] = "#{@model_name.underscore.humanize} was successfully Deleted."
            format.js
            format.html { redirect_to send("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.underscore.humanize} was successfully Deleted." }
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
            format.html { redirect_to send("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.underscore.humanize} was successfully Restored." }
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
        StaffLedgerBook.recalculate_running_balances_for_staff!(@model_object.staff_id)
        @model_object.reload
        @updated_balance = @model_object.balance.to_f

        render json: { updated_balance: @updated_balance }
    end

    def only_credit
        if params[:pdf].present?
            download_staff_ledger_index_pdf!
            return
        end

        @pdf_templates = PdfTemplate.where(table_name: @table_name)
        @reports = Report.where(report_model: @table_name)

        sys_id   = filter_value(:staff_id_eq)
        sys_date = filter_value(:created_at_gteq)
        
        full_scope = @q.result.where('credit > 0')

        @model_listing = full_scope.preload(ROW_PRELOAD).page(params[:page]).per(@custom_pagination)
        assign_ledger_page_and_grand_totals!(full_scope, @model_listing, prefix: '')
        @only_credit_scope_total = full_scope.count

        if sys_id.present? && sys_date.present?
            @total_b = previous_balance_for_scope(
                scope: @model_name.constantize.where(max_credit: nil, max_debit: nil),
                sys_date: sys_date,
                sys_id: sys_id
            )
        end
        
        if request[:csv].present?
            prepare_ledger_list_export!
            download_csv_file(table_name: @table_name, method_name: ledger_csv_export_method_name,
                              controller_name: "#{@table_name}_controller")
        end
        
        respond_to do |format|
            format.js
        end
    end

    def only_debit
        if params[:pdf].present?
            download_staff_ledger_index_pdf!
            return
        end

        @pdf_templates = PdfTemplate.where(table_name: @table_name)
        @reports = Report.where(report_model: @table_name)

        sys_id   = filter_value(:staff_id_eq)
        sys_date = filter_value(:created_at_gteq)
        
        full_scope = @q.result.where('debit > 0')

        @model_listing = full_scope.preload(ROW_PRELOAD).page(params[:page]).per(@custom_pagination)
        assign_ledger_page_and_grand_totals!(full_scope, @model_listing, prefix: '')
        @only_debit_scope_total = full_scope.count

        if sys_id.present? && sys_date.present?
            @total_b = previous_balance_for_scope(
                scope: @model_name.constantize.where(max_credit: nil, max_debit: nil),
                sys_date: sys_date,
                sys_id: sys_id
            )
        end

        if request[:csv].present?
            prepare_ledger_list_export!
            download_csv_file(table_name: @table_name, method_name: ledger_csv_export_method_name,
                              controller_name: "#{@table_name}_controller")
        end

        respond_to do |format|
            format.js
        end
    end

    

    # Trial Balance pane. Loaded on demand from its tab, because the report
    # costs a handful of grouped comparisons against the payments table.
    # @sys_users is Staff.all here -- see set_accounts_data.
    def trial_balance
        @tb_parties = @sys_users
        @tb_accounts = @accounts
        load_trial_balance(@model_name.constantize,
                           default_range: [@start_date, @end_date],
                           per_page: @custom_pagination)

        respond_to do |format|
            format.js
        end
    end

    # Posts the account payment a Trial Balance line should have posted itself.
    def create_payment
        create_missing_payment(@model_object,
                               comment: 'Supplier/Both Payment',
                               fallback: send("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_path"))
    end

    private

    def ledger_debit_credit_net(rel)
        return [0.0, 0.0, 0.0] unless rel

        d = rel.sum(Arel.sql('COALESCE(debit, 0)')).to_f
        c = rel.sum(Arel.sql('COALESCE(credit, 0)')).to_f
        [d, c, c - d]
    end

    def assign_ledger_page_and_grand_totals!(full_scope, paginated_scope, prefix: '')
        suffix = prefix.to_s
        page_ids = paginated_scope.ids
        debit_p, credit_p, net_p =
            if page_ids.empty?
                [0.0, 0.0, 0.0]
            else
                ledger_debit_credit_net(full_scope.where(id: page_ids))
            end

        debit_g, credit_g, net_g = ledger_debit_credit_net(full_scope)

        instance_variable_set("@sum_debit#{suffix}", debit_p)
        instance_variable_set("@sum_credit#{suffix}", credit_p)
        instance_variable_set("@mean_sum#{suffix}", net_p)
        instance_variable_set("@grand_sum_debit#{suffix}", debit_g)
        instance_variable_set("@grand_sum_credit#{suffix}", credit_g)
        instance_variable_set("@grand_mean_sum#{suffix}", net_g)
    end

    # Scopes @sorted_data for PDF/CSV when a Report is chosen (extra_json["variant"], "export_order")
    # or for only_credit / only_debit legacy exports without a report id.
    def prepare_ledger_list_export!
        # Include associations for PDF templates (PDF exporter uses as_json payload).
        # An entry booked from a salary or salary detail has no comment or
        # account of its own: both stay on the salary (Salary and
        # SalaryDetail#create_total_balance), so the Comment cell reads them there.
        @pdf_export_as_json_options = {
            include: {
                staff: { only: %i[id name code] },
                account: { only: %i[id title] },
                salary: { only: %i[id comment], include: { account: { only: %i[id title] } } },
                salary_detail: { only: %i[id comment] }
            }
        }
        @pdf_export_preload = ROW_PRELOAD

        base = @q.result
        base = base.where('credit > 0') if action_name == 'only_credit'
        base = base.where('debit > 0') if action_name == 'only_debit'

        report_for_export = Report.find_by(id: params[:report]) if params[:report].present?
        dir = ledger_export_sort_direction(report: report_for_export)
        ordered = base.order(created_at: dir, id: dir)

        if report_for_export&.report_model == @table_name
            extra = report_for_export.extra_json
            extra = extra.with_indifferent_access if extra.is_a?(Hash)
            variant = extra[:variant].to_s.presence || 'all'

            @sorted_data = case variant
                           when 'credit_only' then ordered.where('credit > 0')
                           when 'debit_only' then ordered.where('debit > 0')
                           when 'short_comment' then ordered.where.not(comment: [nil, ''])
                           else ordered
                           end
            return
        end

        @sorted_data = %w[only_credit only_debit].include?(action_name) ? ordered : nil
        @pdf_export_extras = { from: @start_date, to: @end_date }
    end

    STAFF_LEDGER_PDF_DEFAULT_TITLE = 'Staff Ledger Books Pdf for index'
    STAFF_LEDGER_PDF_OPENING_TITLE = 'Staff Ledger Books Pdf for index (Opening Balance)'
    STAFF_LEDGER_PDF_LAYOUT_OPENING = 'opening_balance'

    private_constant :STAFF_LEDGER_PDF_DEFAULT_TITLE, :STAFF_LEDGER_PDF_OPENING_TITLE, :STAFF_LEDGER_PDF_LAYOUT_OPENING

    def staff_ledger_opening_balance_pdf?
        params[:pdf_layout].to_s == STAFF_LEDGER_PDF_LAYOUT_OPENING
    end

    def staff_ledger_index_pdf_template
        title = staff_ledger_opening_balance_pdf? ? STAFF_LEDGER_PDF_OPENING_TITLE : STAFF_LEDGER_PDF_DEFAULT_TITLE
        PdfTemplate.find_by(table_name: @table_name, method_name: 'index', title: title)
    end

    def download_staff_ledger_index_pdf!
        prepare_ledger_list_export!
        method_name = ledger_pdf_export_method_name
        record = staff_ledger_index_pdf_template if method_name == 'index'
        @pdf_export_template_record = record
        download_pdf_file(
            table_name: @table_name,
            method_name: method_name,
            controller_name: "#{@table_name}_controller",
            template: record&.content
        )
    end

    def ledger_pdf_export_method_name
        params[:pdf].to_s == 'show' ? 'show' : 'index'
    end

    def ledger_csv_export_method_name
        params[:csv].to_s == 'show' ? 'show' : 'index'
    end

    # :asc / :desc from Report.extra_json["export_order"] (seeded) or params[:export_order] fallback.
    def ledger_export_sort_direction(report:)
        if report&.report_model == @table_name
            ex = report.extra_json
            ex = ex.with_indifferent_access if ex.is_a?(Hash)
            return :desc if ex.is_a?(Hash) && ex[:export_order].to_s.downcase == 'desc'

            return :asc
        end
        return :desc if params[:export_order].to_s.downcase == 'desc'

        :asc
    end

    def v2_ledger_book_receipt_pdf_template
        case @pos_setting_sys_type_downcase
        when 'coldstorage'
            'v2/coldstorage/staff_ledger_books/create'
        when 'taxi'
            'v2/taxi/staff_ledger_books/create'
        else
            'v2/zerobase/staff_ledger_books/create'
        end
    end

    # Use callbacks to share common setup and constraints between actions.
    def set_model_object
        # with_deleted: a repeated DELETE for a row already gone must not 404, or
        # crm_scaffold.js falls back to a real POST and flashes on the next page.
        @model_object = @model_name.constantize.with_deleted.find(params[:id])
    end

    def set_basic_data
        @table_name = 'staff_ledger_books'
        @object_name = 'staff_ledger_book'
        @model_name = 'StaffLedgerBook'
    end

    def set_accounts_data
        @customers = Staff.all
        @accounts = Account.all
        # Views were copied from SysUser ledger; keep var name for now.
        @sys_users = Staff.all
    end

    # Dropdowns for ledger form partial (_form.html.erb); required when create fails and renders :new
    # (create action does not run set_accounts_data).
    def prepare_ledger_book_form_collections
        @suppliers = Staff.all
        @customers = Staff.all
        @accounts = Account.all
        @account = current_user.user_account
    end

    # A refused transfer goes back to the transfer form (not :new, which has no
    # To select), showing what was typed: create rewrote the comment and
    # cleared `status` on the way.
    def render_transfer_form_again(errors)
        @model_object = @model_name.constantize.new(model_object_params)
        @model_object.errors.merge!(errors)
        set_accounts_data
        render :transfer, status: :unprocessable_entity
    end

    # Never trust parameters from the scary internet, only allow the white list through.
    def model_object_params
        params.require(@object_name).permit(:staff_id, :debit, :credit, :max_credit, :max_debit, :balance, :comment, :created_at, :account_id,
            :status, :bank_detail, :purchase_sale_detail_id, images: [],
            follow_ups_attributes: %i[id reminder_type task_type task_type_id priority created_by
                                      assigned_to_id date comment followable_id followable_type _destroy])
    end

    def load_follow_up_users
        created_by_ids = current_user&.created_by_ids_list_to_view
        roles_mask     = current_user&.allowed_to_view_roles_mask_for
        @users = User.where(roles_mask: roles_mask)
                     .where('company_type=? or created_by_id=?', current_user&.company_type, created_by_ids)
    end

    # GET /new should not raise ParameterMissing if no form params yet.
    def model_object_params_for_new
        params.fetch(@object_name, {}).permit(:staff_id, :debit, :credit, :comment, :created_at, :account_id, :bank_detail, :payment_method, :payment_detail, images: [])
    end

    def export_file
        export_data("#{@model_name}")
    end

    def previous_balance_for_scope(scope:, sys_date:, sys_id:)
        return nil if sys_id.blank? || sys_date.blank?

        previous_entry = scope
            .where('created_at < ? AND staff_id = ?', sys_date, sys_id)
            .reorder(created_at: :asc)
            .last

        return nil if previous_entry.blank?

        previous_entry.balance.to_f
    end

    def filter_value(key)
        params.dig(:q, key) || params.dig(:d, key)
    end

    def set_filters
        @account_ids = SysUser.where(id: current_user&.extra_settings.try(:[], 'account_ids'))
        # No default date window: the list opens on every entry, and a search
        # with the dates cleared covers all dates. It opened on "since last
        # Thursday" and put that back on any search left without dates, so the
        # dates could never be cleared.
        @start_date = nil
        @end_date = nil

        search_params = params[:q].presence || params[:filters].presence

        if search_params.present?
            search_params = search_params.to_unsafe_h if search_params.respond_to?(:to_unsafe_h)
            search_params = search_params.deep_dup

            @title = search_params['account_title_cont'] || search_params[:account_title_cont]
            @start_date = search_params['created_at_gteq'].presence || search_params[:created_at_gteq].presence || search_params['from_date'].presence || search_params[:from_date].presence
            @end_date = search_params['created_at_lteq'].presence || search_params[:created_at_lteq].presence || search_params['to_date'].presence || search_params[:to_date].presence
            @transaction_type = search_params['transaction_type_eq'] || search_params[:transaction_type_eq]

            if @start_date.present? && (search_params['created_at_gteq'].blank? && search_params[:created_at_gteq].blank?)
                search_params['created_at_gteq'] = @start_date
            end
            if @end_date.present? && (search_params['created_at_lteq'].blank? && search_params[:created_at_lteq].blank?)
                search_params['created_at_lteq'] = @end_date
            end

            if (search_params['created_at_lteq'] || search_params[:created_at_lteq]).present?
                end_date = (search_params['created_at_lteq'] || search_params[:created_at_lteq]).to_date.end_of_day
                search_params['created_at_lteq'] = end_date if search_params.key?('created_at_lteq')
                search_params[:created_at_lteq] = end_date if search_params.key?(:created_at_lteq)
            end

        @q = @model_name.constantize.where(max_credit: nil, max_debit: nil).ransack(search_params)
        else
        @q = @model_name.constantize.where(max_credit: nil, max_debit: nil).ransack(params[:q])
        end
    end

    def pos_extra_settings
        @pos_setting&.extra_settings
    end

    def ledger_counterpart_max_rules_active?
        es = pos_extra_settings
        return true if es&.dig('max_credit_lb').present? || es&.dig('max_debit_lb').present?

        es&.dig('max_credit_pay').present? || es&.dig('max_debit_pay').present?
    end

    def ledger_counter_debit_threshold_for_compare
        es = pos_extra_settings
        if es&.dig('max_credit_lb').present? || es&.dig('max_debit_lb').present?
            es.fetch('max_debit_lb', 0).to_i
        else
            es.fetch('max_debit_pay', 0).to_i
        end
    end

    def apply_main_ledger_max_thresholds!
        es = pos_extra_settings
        if es&.dig('max_credit_lb').present? || es&.dig('max_debit_lb').present?
            pos_credit_value = es.fetch('max_credit_lb', 0).to_i
            pos_debit_value = es.fetch('max_debit_lb', 0).to_i
            @model_object.max_credit = @model_object.credit if @model_object.credit.to_i >= pos_credit_value
            @model_object.max_debit = @model_object.debit if @model_object.debit.to_i >= pos_debit_value
            @model_object.credit = 0 if @model_object.credit.to_i >= pos_credit_value
            @model_object.debit = 0 if @model_object.debit.to_i >= pos_debit_value
        elsif es&.dig('max_credit_pay').present? || es&.dig('max_debit_pay').present?
            pos_credit_value = es.fetch('max_credit_pay', 0).to_i
            pos_debit_value = es.fetch('max_debit_pay', 0).to_i
            @model_object.max_credit = @model_object.credit if @model_object.credit.to_i >= pos_credit_value
            @model_object.max_debit = @model_object.debit if @model_object.debit.to_i >= pos_debit_value
            @model_object.credit = 0 if @model_object.credit.to_i >= pos_credit_value
            @model_object.debit = 0 if @model_object.debit.to_i >= pos_debit_value
        end
    end

    # Balance after all existing ledger rows for this user (opening + sum(credit − debit)).
    # Does not include a row being inserted in the same request before save.
    def ledger_balance_before_new_entry(staff_id)
        return 0.0 if staff_id.blank?
        # Legacy v1: base net is sum(credit) - sum(debit).
        # Exclude "max_*" rows from balance math (same as v2 ledger books).
        @model_name.constantize.where(staff_id: staff_id, max_credit: nil, max_debit: nil)
            .sum(Arel.sql("COALESCE(credit,0) - COALESCE(debit,0)")).to_f
    end
end