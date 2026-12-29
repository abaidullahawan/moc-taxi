# frozen_string_literal: true

# UserTypes Controller
class V2::Zerobase::LedgerBooksController < ApplicationController
    include PdfCsvGeneralMethod
    include TrialBalanceTab
    include DuplicatesTransfer

    before_action :check_access
    before_action :set_per_page_pagination, only: %i[index trial_balance]
    before_action :set_basic_data
    before_action :set_model_object, only: %i[show edit update destroy update_balance create_payment]
    # One saved before the user's history limit is refused (HistoryAccess).
    before_action :ensure_history_access, only: %i[show edit update destroy update_balance]
    before_action :set_accounts_data, only: %i[edit index transfer only_credit only_debit trial_balance]
    before_action :set_filters, only: %i[index only_credit only_debit trial_balance]
    before_action :load_follow_up_users, only: %i[new edit create update]

    require 'tempfile'
    require 'csv'
    # GET /user_types
    # GET /user_types.json
    def index
        if params[:ledgerExport].present?
            export_data_user('SysUser')
            return
        end

        if params[:pdf].present?
            download_ledger_index_pdf!
            return
        end

        @csv_templates = CsvTemplate.where(table_name: @table_name)
        @pdf_templates = PdfTemplate.where(table_name: @table_name)
        @reports = Report.where(report_model: @table_name)

        @options_for_archive_select = @model_name.constantize.only_deleted

        # Rows before the user's history limit are left out (HistoryAccess).
        @deleted = within_history_rows(@model_name.constantize.only_deleted).ransack(params[:d], search_key: :d)
        # Default sorting if none provided
        # Newest first, in the order the running balances are worked out
        # (LedgerBook.balances_by_date?): with dated entries, a payment dated
        # before an earlier-saved sale sits below it, so the top row carries
        # the party's latest balance.
        if @q.sorts.empty? && @q.result.any?
            @q.sorts = LedgerBook.balances_by_date? ? ['created_at desc', 'id desc'] : 'id desc'
        end
        @deleted.sorts = 'id desc' if @deleted.sorts.empty? && @deleted.result.any?

        # Match legacy ledger_books_controller: no distinct on Ransack result (same SUM semantics as v1)
        listing_base = @q.result
        deleted_base = @deleted.result

        @model_listing = listing_base.page(params[:page]).per(@custom_pagination)
        @deleted_data = deleted_base.page(params[:page]).per(@custom_pagination)

        sys_id = params.dig(:q, :sys_user_id_eq)
        sys_date = history_from(params.dig(:q, :created_at_gteq))
        deleted_sys_id = params.dig(:d, :sys_user_id_eq)
        deleted_sys_date = history_from(params.dig(:d, :created_at_gteq))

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
        @history_brought_forward = history_brought_forward(sys_id)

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
        if params[:print_receipt].present?
            render_ledger_book_create_receipt!
            return
        end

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
        @model_object = transfer_form_object(side: :sys_user_id, shared: %i[account_id])
    end
    
    # GET /user_types/new
    def new
        prepare_ledger_book_form_collections
        @model_object = @model_name.constantize.new(
            purchase_sale_detail_id: params[:purchase_sale_detail_id],
            sys_user_id: params[:sys_user_id],
            debit: params[:debit],
            bank_detail: params[:comment],
            account_id: ledger_new_initial_account_id,
            sale_other_payment: ledger_sale_other_payment_from_params,
            received_by: params[:received_by]
        )
        VoucherDeposits::MODELS.each do |name|
            model = name.constantize
            voucher = ledger_deposit_from_params(model) or next
            @model_object[model.deposit_key] = voucher.id
            @model_object.comment ||= "#{LEDGER_DEPOSIT_COMMENTS[name]} #{voucher.try(:code_or_number) || "##{voucher.id}"}"
            break
        end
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
            @ledger_book_debit = @model_name.constantize.new(p).request_voucher_code
            @ledger_book_debit.sys_user_id = @ledger_book_debit.status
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
                "#{@ledger_book_debit.sys_user.name} Transfer #{@model_object.credit} To #{@model_object.sys_user.name} | #{@model_object.comment}"
            @model_object.comment =
                "#{@model_object.sys_user.name} Received #{@model_object.credit} From #{@ledger_book_debit.sys_user.name} | #{@model_object.comment}"

            balance_debit = ledger_balance_before_new_entry(p[:status]) +
                            @ledger_book_debit.credit.to_f - @ledger_book_debit.debit.to_f

            @ledger_book_debit.balance = balance_debit unless @ledger_book_debit.max_credit.present? || @ledger_book_debit.max_debit.present?

            @ledger_book_debit.status = ''
            @ledger_book_debit.save!
            @model_object.share_voucher_code(@ledger_book_debit)

            unless @ledger_book_debit.max_credit.present? || @ledger_book_debit.max_debit.present?
                @ledger_book_debit.payments.create(
                    account_id: @ledger_book_debit.account_id,
                    debit: @model_object.credit,
                    credit: nil,
                    comment: 'Supplier/Both Payment | '
                )
            end
        else
            @model_object.comment =
                "#{p[:comment]} || #{p['created_at(3i)']}/#{p['created_at(2i)']}/#{p['created_at(1i)']}"
        end

        apply_main_ledger_max_thresholds!

        balance = ledger_balance_before_new_entry(p[:sys_user_id]) +
                  @model_object.credit.to_f - @model_object.debit.to_f
        @model_object.status = ''
        @model_object.balance = balance unless @model_object.max_credit.present? || @model_object.max_debit.present?

        respond_to do |format|
            if @model_object.save
                if PosSetting.last&.extra_settings&.try(:[], 'ledger_date_adjusted').present?
                    UserLedgerBookJob.perform_later(current_user.superAdmin&.company_type, @model_object.sys_user_id)
                end
                if p[:status].present? && @ledger_book_debit
                    @ledger_book_debit.update(transfer_entry_id: @model_object.id)
                    @model_object.update(transfer_entry_id: @ledger_book_debit.id)
                end
                LedgerBook.recalculate_running_balances_for_sys_user!(@model_object.sys_user_id)
                LedgerBook.recalculate_running_balances_for_sys_user!(p[:status]) if p[:status].present?
                unless @model_object.max_credit.present? || @model_object.max_debit.present?
                    @model_object.modify_account_balance
                    @model_object.update(updated_at: @model_object.created_at)
                end
                PaymentBalanceJob.set(wait: 1.minutes).perform_later(current_user.superAdmin.company_type)
                @phone = @model_object.sys_user&.contact&.phone_with_comma
                if @pos_setting.sms_templates.present? && @phone.present?
                    if @pos_setting.sms_templates['user_new_ledger_credit'].present? && @model_object.credit.to_f > 0
                        send_sms(
                            @model_object.sys_user&.contact&.phone_with_comma,
                            @pos_setting.sms_templates['user_new_ledger_credit'], '', ''
                        )
                    end
                    if @pos_setting.sms_templates['user_new_ledger_debit'].present? && @model_object.debit.to_f > 0
                        send_sms(
                            @model_object.sys_user&.contact&.phone_with_comma,
                            @pos_setting.sms_templates['user_new_ledger_debit'], '', ''
                        )
                    end
                end

                if params[:commit].to_s == 'Save with Print'
                    receipt_url = v2_route("v2_#{@pos_setting_sys_type_downcase}_ledger_book_path",
                                           @model_object, print_receipt: 1)
                    format.html { redirect_to receipt_url }
                    format.json { redirect_to receipt_url }
                    return
                end

                notice = "#{@model_name.underscore.humanize} was successfully created."
                ledger_index_path = v2_ledger_books_index_path
                after_create_path = ledger_books_after_create_redirect_path(ledger_index_path)
                if @pos_setting_sys_type == 'mobileshop'
                    format.html { redirect_to v2_ledger_books_index_url, notice: notice }
                else
                    format.html { redirect_to after_create_path, notice: notice }
                end
                format.json { render :show, status: :created, location: @model_object }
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
            user_ids_to_recalculate = [@model_object.sys_user_id]
            linked_before = @model_object.transfer_entry || @model_object.inverse_transfer_entry
            user_ids_to_recalculate << linked_before.sys_user_id if linked_before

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
            (user_ids_to_recalculate + [@model_object.sys_user_id] + [linked_after&.sys_user_id]).compact.uniq.each do |uid|
                LedgerBook.recalculate_running_balances_for_sys_user!(uid)
            end

            UserLedgerBookJob.perform_later(current_user.superAdmin.company_type, @model_object.sys_user_id)
            AccountPaymentJob.perform_later(current_user.superAdmin.company_type, @model_object.account_id)

            respond_to do |format|
                flash.now[:notice] = "#{@model_name.underscore.humanize} was successfully updated."
                format.html do
                    redirect_to v2_ledger_books_index_url,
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
        @sys_user = @model_object.sys_user
        @account = @model_object.account
        begin
            ActiveRecord::Base.transaction do
                @model_object.destroy! unless @model_object.deleted?
            end

            # Straight away, as update does: the entries after it were counted
            # from it, and the queued job left them showing the old balances
            # until it ran (or for good, while Sidekiq was stopped).
            LedgerBook.recalculate_running_balances_for_sys_user!(@sys_user.id) if @sys_user
            AccountPaymentJob.perform_later(current_user.superAdmin.company_type, @account&.id)

            respond_to do |format|
            flash.now[:notice] = "#{@model_name.underscore.humanize} was successfully Deleted."
            format.js
            format.html { redirect_to v2_ledger_books_index_url, notice: "#{@model_name.underscore.humanize} was successfully Deleted." }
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

        # The other half of a transfer, archived or not. It was looked up with
        # Payment's transfer / reverse_transfer, which LedgerBook does not
        # have, so every restore raised and was rolled back.
        partner = LedgerBook.with_deleted.find_by(id: @model_object.transfer_entry_id) if @model_object.transfer_entry_id
        partner ||= LedgerBook.with_deleted.find_by(transfer_entry_id: @model_object.id)

        ActiveRecord::Base.transaction do
            @model_object.restore
            partner.restore if partner&.deleted?
        end

        # Paranoia restores with update_columns, so no save callback runs: the
        # party's balance and the running balances after the entry (and its
        # transfer partner's) stayed as if it were still deleted.
        [@model_object.sys_user_id, partner&.sys_user_id].compact.uniq.each do |uid|
            LedgerBook.recalculate_running_balances_for_sys_user!(uid)
        end

        respond_to do |format|
            flash.now[:notice] = "#{@model_name.underscore.humanize} was successfully Restored."
            format.js
            format.html { redirect_to v2_ledger_books_index_url, notice: "#{@model_name.underscore.humanize} was successfully Restored." }
        end
    end


    def really_destroy
        @model_object = @model_name.constantize.only_deleted.find(params[:id])
        return refuse_history_access unless history_visible?(@model_object)
        @model_object.really_destroy!

        respond_to do |format|
            flash.now[:notice] = "#{@model_name.underscore.humanize} was deleted permanently."
            format.js
            format.html { redirect_to v2_ledger_books_index_url, notice: "#{@model_name.underscore.humanize} was deleted permanently." }
            format.json { render :show, status: :ok, location: @model_object }
        end
    end  

    def update_balance
        LedgerBook.recalculate_running_balances_for_sys_user!(@model_object.sys_user_id)
        @model_object.reload
        @updated_balance = @model_object.balance.to_f

        render json: { updated_balance: @updated_balance }
    end

    def only_credit
        if params[:pdf].present?
            download_ledger_index_pdf!
            return
        end

        @pdf_templates = PdfTemplate.where(table_name: @table_name)
        @reports = Report.where(report_model: @table_name)

        sys_id   = filter_value(:sys_user_id_eq)
        sys_date = history_from(filter_value(:created_at_gteq))
        
        full_scope = @q.result.where('credit > 0')

        @model_listing = full_scope.page(params[:page]).per(@custom_pagination)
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
            download_ledger_index_pdf!
            return
        end

        @pdf_templates = PdfTemplate.where(table_name: @table_name)
        @reports = Report.where(report_model: @table_name)

        sys_id   = filter_value(:sys_user_id_eq)
        sys_date = history_from(filter_value(:created_at_gteq))

        full_scope = @q.result.where('debit > 0')

        @model_listing = full_scope.page(params[:page]).per(@custom_pagination)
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
                               comment: 'User LedgerBook Payment',
                               fallback: v2_ledger_books_index_path)
    end

    private

    def ledger_debit_credit_net(rel)
        return [0.0, 0.0, 0.0] unless rel

        d = rel.sum(Arel.sql('COALESCE(debit, 0)')).to_f
        c = rel.sum(Arel.sql('COALESCE(credit, 0)')).to_f
        [d, c, c - d]
    end

    # Page: @sum_debit, @mean_sum; grand over full filtered scope: @grand_sum_debit, @grand_mean_sum.
    # prefix "_deleted" sets @sum_debit_deleted, @grand_mean_sum_deleted, etc.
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
        # Nested attrs for PdfTemplate (DB) exports — match legacy list columns (user, account, comment).
        # pdf_details: the document's lines, carriage, GST and PO# under the
        # comment, as the v1 ledger PDF printed them.
        @pdf_export_as_json_options = {
            include: {
                sys_user: { only: %i[id name code] },
                account: { only: %i[id title] }
            },
            methods: %i[pdf_details]
        }
        @pdf_export_preload = ledger_pdf_preload

        base = @q.result
        base = base.where('credit > 0') if action_name == 'only_credit'
        base = base.where('debit > 0') if action_name == 'only_debit'

        report_for_export = Report.find_by(id: params[:report]) if params[:report].present?
        dir = ledger_export_sort_direction(report: report_for_export)
        ordered = base.order(created_at: dir, id: dir)

        @sorted_data =
            if report_for_export&.report_model == @table_name
                extra = report_for_export.extra_json
                extra = extra.with_indifferent_access if extra.is_a?(Hash)
                variant = extra[:variant].to_s.presence || 'all'

                case variant
                when 'credit_only' then ordered.where('credit > 0')
                when 'debit_only' then ordered.where('debit > 0')
                when 'short_comment' then ordered.where.not(comment: [nil, ''])
                else ordered
                end
            elsif %w[only_credit only_debit].include?(action_name)
                ordered
            end

        @pdf_export_extras = ledger_pdf_extras
    end

    # Each row's pdf_details reads its voucher or order and their lines; loaded
    # here in a few queries rather than several per row. Only the keys this
    # tenant's ledger_books has: some tenants predate the voucher split.
    def ledger_pdf_preload
        lines = %i[product item]
        by_key = {
            'sale_id' => { sale: { sale_items: lines } },
            'purchase_id' => { purchase: { purchase_items: lines } },
            'sale_return_id' => { sale_return: { sale_return_items: lines } },
            'purchase_return_id' => { purchase_return: { purchase_return_items: lines } },
            'sale_order_id' => { sale_order: { order_items: lines } },
            'purchase_order_id' => { purchase_order: { order_items: lines } },
            'order_id' => { legacy_order: { order_items: lines } }
        }
        present = LedgerBook.connection.schema_cache.columns_hash(LedgerBook.table_name).keys
        [:sys_user, :account] + by_key.slice(*present).values
    end

    # The block under the ledger PDF's table: each product the party bought,
    # sold and returned in the date range, with its quantity and amount.
    def ledger_pdf_extras
        from = history_from(@start_date)
        { from: from.respond_to?(:strftime) ? from.to_date.iso8601 : from, to: @end_date }
    end

    # [title, sources], each source [line model, its header, the line's amount
    # column, which of its lines]: :sold / :returned split an invoice's lines
    # by purchase_sale_type (an invoice can carry a return line, an exchange),
    # nil takes every line of a return voucher.
    LEDGER_PDF_PRODUCT_SECTIONS = [
        ['Sale Product Details', [['SaleItem', :sale, 'total_sale_price', :sold]]],
        ['Sale Return Product Details', [['SaleReturnItem', :sale_return, 'total_sale_price', nil],
                                         ['SaleItem', :sale, 'total_sale_price', :returned]]],
        ['Purchase Product Details', [['PurchaseItem', :purchase, 'total_cost_price', :sold]]],
        ['Purchase Return Product Details', [['PurchaseReturnItem', :purchase_return, 'total_cost_price', nil],
                                             ['PurchaseItem', :purchase, 'total_cost_price', :returned]]]
    ].freeze

    # [{ title:, rows: [[product, qty, amount], ...], total_qty:, total_amount: }],
    # each over the voucher's party and date. Every section always, an empty
    # one included, so the summary reads the same for every party.
    def ledger_pdf_product_sections(sys_id)
        # From the user's history limit at the earliest (HistoryAccess).
        from = history_from(@start_date)
        range = (from.to_date.beginning_of_day if from.present?)..(@end_date.to_date.end_of_day if @end_date.present?)

        LEDGER_PDF_PRODUCT_SECTIONS.filter_map do |title, sources|
            sums = Hash.new { |hash, product| hash[product] = [0.0, 0.0] }
            sources.each do |model_name, header, amount_column, lines|
                ledger_pdf_product_sums(model_name.constantize, header, amount_column, lines, sys_id, range)
                    .each do |product, qty, amount|
                        sums[product][0] += qty.to_f
                        sums[product][1] += amount.to_f
                    end
            end
            rows = sums.sort_by { |product, _| product.to_s.downcase }
                       .map { |product, (qty, amount)| [product, qty.round(2), amount.round(2)] }

            { title: title, rows: rows,
              total_qty: rows.sum { |row| row[1] }.round(2), total_amount: rows.sum(&:last).round(2) }
        rescue ActiveRecord::StatementInvalid => e
            # A tenant without the split voucher tables: no section, not a 500.
            Rails.logger.warn("[ledger PDF] #{title} skipped: #{e.message.truncate(200)}")
            nil
        end
    end

    # [[product, qty, amount], ...] of one line model, by product (or item).
    def ledger_pdf_product_sums(model, header, amount_column, lines, sys_id, range)
        header_table = model.reflect_on_association(header).klass.table_name
        conditions = {}
        conditions[:sys_user_id] = sys_id if sys_id
        conditions[:created_at] = range if range.begin || range.end

        # No party and no dates: every voucher. (An empty hash here would be
        # 1=0, and the summary said "No products in this period".)
        scope = model.joins(header).left_joins(:product, :item)
        scope = scope.where(header_table => conditions) if conditions.any?
        scope = scope.where(purchase_sale_type: [nil, 'Sale_type']) if lines == :sold
        scope = scope.where(purchase_sale_type: 'Return_type') if lines == :returned

        name = Arel.sql('COALESCE(products.title, items.title)')
        scope.group(name)
             .pluck(name, Arel.sql("SUM(#{model.table_name}.quantity)"),
                    Arel.sql("SUM(#{model.table_name}.#{amount_column})"))
    end

    # Default wide "User Ledger Book" vs optional Opening Balance layout
    # (?pdf_layout=opening_balance), as products' With/Without stock exports.
    LEDGER_PDF_DEFAULT_TITLE = 'Ledger Books Pdf for index'
    LEDGER_PDF_OPENING_TITLE = 'Ledger Books Pdf for index (Opening Balance)'
    LEDGER_PDF_LAYOUT_OPENING = 'opening_balance'
    # Rawahel SAR layout in code (not each tenant's pdf_templates row), as leads EXPORT_PDF_TEMPLATE.
    USER_LEDGER_SAR_PDF_TEMPLATE = Rails.root.join('app/views/pdf_exports/ledger_books_user_ledger_sar.html.erb')
    USER_LEDGER_SAR_PDF_SETTINGS = '{"header": false, "footer": true, "page_size": "A4", ' \
                                   '"orientation": "Portrait", "footer_variant": "user_ledger_sar"}'

  private_constant :LEDGER_PDF_DEFAULT_TITLE, :LEDGER_PDF_OPENING_TITLE, :LEDGER_PDF_LAYOUT_OPENING,
                   :USER_LEDGER_SAR_PDF_TEMPLATE, :USER_LEDGER_SAR_PDF_SETTINGS

    def ledger_opening_balance_pdf?
        params[:pdf_layout].to_s == LEDGER_PDF_LAYOUT_OPENING
    end

    def ledger_index_pdf_template
        title = ledger_opening_balance_pdf? ? LEDGER_PDF_OPENING_TITLE : LEDGER_PDF_DEFAULT_TITLE
        PdfTemplate.find_by(table_name: @table_name, method_name: 'index', title: title)
    end

    def download_ledger_index_pdf!
        prepare_ledger_list_export!
        export_scope = @sorted_data.presence || @q.result
        LedgerBook.preload_legacy_vouchers_for_export!(export_scope)
        method_name = ledger_pdf_export_method_name
        record = ledger_index_pdf_template if method_name == 'index'
        if method_name == 'index' && !ledger_opening_balance_pdf?
            @pdf_export_template_record = ledger_user_ledger_sar_pdf_settings_record
            template_body = File.read(USER_LEDGER_SAR_PDF_TEMPLATE)
        else
            @pdf_export_template_record = record
            template_body = record&.content
        end
        download_pdf_file(
            table_name: @table_name,
            method_name: method_name,
            controller_name: "#{@table_name}_controller",
            template: template_body
        )
    end

    def ledger_user_ledger_sar_pdf_settings_record
        Struct.new(:content, :extra_settings).new('', USER_LEDGER_SAR_PDF_SETTINGS)
    end

    # Row-menu ?pdf=show / ?csv=show (crm_row_menu) vs list exports (?pdf=index).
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
            'v2/coldstorage/ledger_books/create'
        when 'taxi'
            'v2/taxi/ledger_books/create'
        else
            'v2/zerobase/ledger_books/create'
        end
    end

    # Use callbacks to share common setup and constraints between actions.
    def set_model_object
        # with_deleted: a repeated DELETE for a row already gone must not 404, or
        # crm_scaffold.js falls back to a real POST and flashes on the next page.
        @model_object = @model_name.constantize.with_deleted.find(params[:id])
    end

    def set_basic_data
        @table_name = 'ledger_books'
        @object_name = 'ledger_book'
        @model_name = 'LedgerBook'
    end

    def set_accounts_data
        @customers = SysUser.all
        @accounts = Account.all
        @sys_users = SysUser.all
    end

    # Dropdowns for ledger form partial (_form.html.erb); required when create fails and renders :new
    # (create action does not run set_accounts_data).
    def prepare_ledger_book_form_collections
        @suppliers = SysUser.all
        @customers = SysUser.where.not(user_group: %w[Supplier Both])
        @accounts = Account.all
        @account = current_user.user_account
    end

    # Add Deposit (and similar) passes purchase_sale_detail_id; pre-select first account by title to match dropdown order.
    def ledger_new_initial_account_id
        if params[:account_id].present?
            id = params[:account_id].to_i
            return id if id.positive?
        end

        if params[:purchase_sale_detail_id].present?
            @accounts.order(:title).limit(1).pick(:id) || @account
        end
    end

    LEDGER_DEPOSIT_COMMENTS = {
        'Sale' => 'Deposit for sales invoice', 'Purchase' => 'Payment for purchase',
        'SaleReturn' => 'Payment for sale return', 'PurchaseReturn' => 'Payment for purchase return',
        'Settlement' => 'Payment for damage / settlement'
    }.freeze

    # The voucher an Add Deposit / Add payment entry pays towards
    # (?sale_deposit_id=, ?purchase_deposit_id=, ?sale_return_deposit_id=,
    # ?purchase_return_deposit_id=, ?settlement_deposit_id= -- see
    # DepositsForVoucher), when this tenant has the column and the voucher.
    def ledger_deposit_from_params(model)
        key = model.deposit_key
        return nil unless params[key].present? && model.deposits_supported?

        model.find_by(id: params[key].to_i)
    end

    # Sale/voucher id from Add Deposit (?sale_other_payment=) — persisted on ledger row.
    def ledger_sale_other_payment_from_params
        return nil unless params[:sale_other_payment].present?

        id = params[:sale_other_payment].to_i
        id.positive? ? id : nil
    end

    # The tags that make an entry a later payment towards a voucher.
    def ledger_deposit_keys
        VoucherDeposits::MODELS.map { |name| name.constantize.deposit_key.to_sym }
    end

    # Never trust parameters from the scary internet, only allow the white list through.
    def model_object_params
        params.require(@object_name).permit(:sys_user_id, :debit, :credit, :max_credit, :max_debit, :balance, :comment, :created_at, :account_id,
            :status, :bank_detail, :purchase_sale_detail_id, :received_by, :sale_other_payment, *ledger_deposit_keys, images: [],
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

    def previous_balance_for_scope(scope:, sys_date:, sys_id:)
        return nil if sys_id.blank? || sys_date.blank?

        previous_entry = scope
            .where('created_at < ? AND sys_user_id = ?', sys_date, sys_id)
            .reorder(created_at: :asc, id: :asc) # same time: the later-saved entry is last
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

            @q = ledger_list_base.ransack(search_params)
        else
            @q = ledger_list_base.ransack(params[:q])
        end
    end

    # The entries listed: rows from the user's history limit on (HistoryAccess).
    # Each row stores its running balance, so those shown keep theirs.
    def ledger_list_base
        within_history_rows(@model_name.constantize.where(max_credit: nil, max_debit: nil))
    end

    # With the history limit and a party picked: the party's balance carried
    # in from before the limit (the stored balance of its last earlier row).
    def history_brought_forward(sys_id)
        return nil if history_floor.nil? || sys_id.blank?

        previous_balance_for_scope(scope: @model_name.constantize.where(max_credit: nil, max_debit: nil),
                                   sys_date: history_floor, sys_id: sys_id).to_f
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

    def render_ledger_book_create_receipt!
        request.format = :pdf
        @ledger_book = @model_object
        @ledger_receipt_return_url = v2_ledger_books_index_path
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

    def v2_ledger_books_index_path(*args, **options)
        v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_path", *args, **options)
    end

    def v2_ledger_books_index_url(*args, **options)
        v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url", *args, **options)
    end

    # After create, honour the referrer unless it is a legacy /v2/<type>/ledger_books bookmark.
    def ledger_books_after_create_redirect_path(ledger_index_path)
        referrer = get_request_referrer
        return ledger_index_path if referrer.blank?
        return ledger_index_path if referrer.match?(%r{/v2/})

        referrer
    end

    # Balance after all existing ledger rows for this user (opening + sum(credit − debit)).
    # Does not include a row being inserted in the same request before save.
    def ledger_balance_before_new_entry(sys_user_id)
        return 0.0 if sys_user_id.blank?

        user = SysUser.find_by(id: sys_user_id)
        base = user&.opening_balance.to_f || 0.0
        delta = @model_name.constantize.where(sys_user_id: sys_user_id)
                .sum(Arel.sql("COALESCE(credit,0) - COALESCE(debit,0)"))
        base + delta.to_f
    end
end