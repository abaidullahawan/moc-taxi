class LedgerBooksController < ApplicationController
  # The combine-ledger, pending-bill and mazdoori screens were the legacy
  # cold-storage flow on purchase_sale_details (InWard / OutWard invoices),
  # since replaced by the cold-storage module (ColdStorageInward /
  # ColdStorageOutward). Retired with the legacy invoices: they redirect.
  RETIRED_COLD_STORAGE_ACTIONS = %i[combine_ledger combine_ledger_with_items pending_bills
                                    update_mazdoori_rent show_combine_ledger_with_items].freeze
  before_action :leave_retired_cold_storage_screen, only: RETIRED_COLD_STORAGE_ACTIONS
  before_action :check_access
  include LedgerBooksCsvMethods
  include PdfCsvGeneralMethod
  include LedgerBooksHelper
  include TrialBalanceTab
  before_action :set_ledger_book, only: %i[show edit update destroy create_payment]

  # GET /ledger_books
  # GET /ledger_books.json
  def index
    @pos_setting = PosSetting.last
    export_data_user('SysUser') if params[:ledgerExport].present?

    if @pos_setting.sys_type.eql?('MobileShop')
      @created_at_gteq = params[:q]&.[](:created_at_gteq) || nil
      @created_at_lteq = params[:q]&.[](:created_at_lteq) || nil
    else
      @created_at_gteq = params[:q]&.[](:created_at_gteq) || Date.new(Date.today.year, 1, 1).strftime('%Y-%m-%d')
      @created_at_lteq = DateTime.now
    end
    if params[:q].present?
      @sys_user = if params[:q][:sys_user_id_eq].present?
                    SysUser.find(params[:q][:sys_user_id_eq])
                  else
                    SysUser.new(created_at: DateTime.now, opening_balance: 0)
                  end
    end
    if params[:q].present?
      @department = params[:q][:department_id]
      @created_at_gteq = params[:q][:created_at_gteq] if params[:q][:created_at_gteq].present?
      @created_at_lteq = params[:q][:created_at_lteq] if params[:q][:created_at_lteq].present?
      if params[:q][:created_at_lteq].present?
        params[:q][:created_at_lteq] =
          params[:q][:created_at_lteq].to_date.end_of_day
      end
      @title = params[:q][:sys_user_id_eq]
      @code = params[:q][:credit_eq]
      @q = LedgerBook.where(max_credit: nil, max_debit: nil).ransack(params[:q])
    else
      @sys_user = SysUser.new(opening_balance: 0)
      @q = LedgerBook.where(created_at: @created_at_gteq&.to_date&.beginning_of_day..@created_at_lteq&.to_date&.end_of_day, max_credit: nil, max_debit: nil).ransack
    end

    @ledger_searchs = SysUser.all
    # @purchase_sale_details = @p.result
    @options_for_select = LedgerBook.all
    @custom_pagination = params[:limit].present? ? params[:limit] : 25
    @custom_pagination = @pos_setting.custom_pagination['ledger_books'] if @pos_setting&.custom_pagination.present? && @pos_setting&.custom_pagination['ledger_books'].present?
    @ledger_books = @q.result.page(params[:page]).per(@custom_pagination)
    @ledger_books_all = @ledger_books.select('SUM(debit) as sum_debit', 'SUM(credit) as sum_credit',
                                             'SUM(credit)-SUM(debit) as mean_sum')
    @customers = SysUser.all

    @user_count = []
    @user_count.push(@q.result.where('balance > 0').count)
    @user_count.push(@q.result.where('balance < 0').count)
    @user_count.push(@q.result.where('balance = 0').count)

    @balance_sum = []
    @balance_sum.push(@q.result.where('balance > 0').sum(:balance).to_f)
    @balance_sum.push(@q.result.where('balance < 0').sum(:balance).to_f)

    @jama_by_date = @q.result.group('date(ledger_books.created_at)').where('balance > 0').count(:balance)
    @benam_by_date = @q.result.group('date(ledger_books.created_at)').where('balance < 0').count(:balance)
    @nil_by_date = @q.result.group('date(ledger_books.created_at)').where('balance = 0').count(:balance)
    @jama_keys = @jama_by_date.keys
    @jama_total = @jama_by_date.values
    @benam_total = @benam_by_date.values
    @nil_total = @nil_by_date.values
    @debit_by_date = @q.result.group('date(ledger_books.created_at)').sum(:debit)
    @debit_by_date_sorted = @debit_by_date.map { |a| [a.first, a.last.to_f] }.to_h
    @credit_by_date = @q.result.group('date(ledger_books.created_at)').sum(:credit)
    @credit_by_date_sorted = @credit_by_date.map { |a| [a.first, a.last.to_f] }.to_h
    @debit_keys = @debit_by_date_sorted.keys
    @debit_values = @debit_by_date_sorted.values
    @credit_values = @credit_by_date_sorted.values
    
    ledger_credit_debit_report
    load_ledger_trial_balance if trial_balance_tab?

    if params[:submit_pdf].present? or params[:submit_pdf_without].present? or params[:desc_email].present? or params[:submit_pdf_short].present? or params[:submit_csv_without].present? or params[:submit_csv].present? or params[:submit_csv_short].present?
      @sys_users = SysUser.all
      sys_user_id = params[:q][:sys_user_id_eq].present? ? params[:q][:sys_user_id_eq] : @sys_users
      @products_sale_total = Sale.joins(sale_items: :product).where(kind: 'Sale', 'sale_items.purchase_sale_type': 'Sale_type').where(
        sys_user_id: sys_user_id, created_at: @created_at_gteq&.to_date&.beginning_of_day..@created_at_lteq&.to_date&.end_of_day, kind: 'Sale'
      ).sum(:total_sale_price)
      products_sale_purchase_data(sys_user_id)

      @product_carriage = Sale.where(sys_user_id: sys_user_id,
                                                   created_at: @created_at_gteq&.to_date&.beginning_of_day..@created_at_lteq&.to_date&.end_of_day, kind: 'Sale').sum(:carriage)
      @product_loading = Sale.where(sys_user_id: sys_user_id,
                                                  created_at: @created_at_gteq&.to_date&.beginning_of_day..@created_at_lteq&.to_date&.end_of_day, kind: 'Sale').sum(:loading)


      @q.sorts = ['created_at desc', 'id desc'] if @q.result.count > 0

      if params[:desc_email].present?
        @pos_setting = PosSetting.first
        @ledger_books_pdf = @q.result
        @pdf_index = render_to_string(pdf: 'Desc - Ledger book', template: 'ledger_books/index.pdf.erb',
                                      filename: 'Desc - Ledger book')
      else
        @ledger_books_pdf = @q.result
        request.format = 'pdf'
      end
      # submit_csv_without
      if params[:submit_csv_without].present? or params[:submit_csv].present? or params[:submit_csv_short].present?
        @ledger_books_csv = @q.result(distinct: true)
        createCSV
      else

        tempName = '[' + LedgerBook.where(id: @ledger_books.ids).joins(:sys_user).pluck('name').uniq.join(' ') + ']'

        print_pdf("#{tempName}-LedgerBook -" + @created_at_gteq.to_s + ' to ' + @created_at_lteq.to_s, 'pdf.html',
                  'A4')

      end
    # 2nd if
    elsif params[:submit_form].present? or params[:submit_form_without].present? or params[:asc_email].present? or params[:submit_form_without_csv].present? or params[:submit_form_csv].present?
      @sys_users = SysUser.all
      sys_user_id = params[:q][:sys_user_id_eq].present? ? params[:q][:sys_user_id_eq] : @sys_users

      @products_purchase_count_return = Purchase.joins(purchase_items: :product).where(kind: 'Purchase', 'purchase_items.purchase_sale_type': 'Return_type').where(
        sys_user_id: sys_user_id, created_at: @created_at_gteq&.to_date&.beginning_of_day..@created_at_lteq&.to_date&.end_of_day, kind: 'Purchase'
      ).group(:title).sum('purchase_items.quantity')
      @products_sale_total = Sale.joins(sale_items: :product).where(kind: 'Sale').where(
        sys_user_id: sys_user_id, created_at: @created_at_gteq&.to_date&.beginning_of_day..@created_at_lteq&.to_date&.end_of_day, kind: 'Sale'
      ).sum(:total_sale_price)
      products_sale_purchase_data(sys_user_id)

      @product_carriage = Sale.where(sys_user_id: sys_user_id,
                                                   created_at: @created_at_gteq&.to_date&.beginning_of_day..@created_at_lteq&.to_date&.end_of_day, kind: 'Sale').sum(:carriage)
      @product_loading = Sale.where(sys_user_id: sys_user_id,
                                                  created_at: @created_at_gteq&.to_date&.beginning_of_day..@created_at_lteq&.to_date&.end_of_day, kind: 'Sale').sum(:loading)

      @q.sorts = ['created_at asc', 'id asc'] if @q.result.count > 0
      if params[:asc_email].present?
        @pos_setting = PosSetting.first
        @ledger_books_pdf = @q.result
        @pdf_index = render_to_string(pdf: 'Asc - Ledger book', template: 'ledger_books/index.pdf.erb',
                                      filename: 'Asc - Ledger book')
      else
        @ledger_books_pdf = @q.result
        request.format = 'pdf'
      end
      # pdf and csv
      if params[:submit_form_without_csv].present? or params[:submit_form_csv].present?
        @ledger_books_csv = @q.result(distinct: true)
        createCSV
      else
        pdfName = '[' + LedgerBook.where(id: @ledger_books.ids).joins(:sys_user).pluck('name').uniq.join(' ') + ']'
        print_pdf("#{pdfName}-LedgerBook -" + @created_at_gteq.to_s + ' to ' + @created_at_lteq.to_s, 'pdf.html', 'A4')
      end
    elsif params[:submit_debit].present? or params[:submit_debit_csv].present?
      @debit = true
      if params[:q].present?
        @customer_debit = LedgerBook.joins(:sys_user).where.not('sys_users.user_group': %w[Both
                                                                                           Supplier]).where('debit>0').ransack(params[:q]).result.group('sys_users.name').sum(:debit)
        @supplier_debit = LedgerBook.joins(:sys_user).where('sys_users.user_group': %w[Both
                                                                                       Supplier]).where('debit>0').ransack(params[:q]).result.group('sys_users.name').sum(:debit)
        @customer_credit = LedgerBook.joins(:sys_user).where.not('sys_users.user_group': %w[Both
                                                                                            Supplier]).where(created_at: @created_at_gteq&.to_date&.beginning_of_day..@created_at_lteq&.to_date&.end_of_day).where('credit>0').ransack(params[:q]).result.group('sys_users.name').sum(:credit)
        @supplier_credit = LedgerBook.joins(:sys_user).where('sys_users.user_group': %w[Both
                                                                                        Supplier]).where(created_at: @created_at_gteq&.to_date&.beginning_of_day..@created_at_lteq&.to_date&.end_of_day).where('credit>0').ransack(params[:q]).result.group('sys_users.name').sum(:credit)

        @order_customer_credit = OrderQuery.merged do |orders|
          orders.joins(:sys_user).where.not('sys_users.user_group': %w[Both Supplier])
                .where(created_at: @created_at_gteq&.to_date&.beginning_of_day..@created_at_lteq&.to_date&.end_of_day)
                .where("#{orders.table_name}.amount > 0").group('sys_users.name').sum(:amount)
        end
        @sale_customer_credit = VoucherQuery.group_sum(VoucherQuery.headers.map do |vouchers|
          vouchers.joins(:sys_user).where.not('sys_users.user_group': %w[Both Supplier])
                  .where(created_at: @created_at_gteq&.to_date&.beginning_of_day..@created_at_lteq&.to_date&.end_of_day)
                  .where("#{vouchers.table_name}.amount > 0")
        end, 'sys_users.name', :amount)

        @customer_debit_date = LedgerBook.joins(:sys_user).where.not('sys_users.user_group': %w[Both Supplier]).where('debit>0').ransack(params[:q]).result.group(
          'sys_users.name', 'created_at'
        ).sum(:debit)
        @supplier_debit_date = LedgerBook.joins(:sys_user).where('sys_users.user_group': %w[Both Supplier]).where('debit>0').ransack(params[:q]).result.group(
          'sys_users.name', 'created_at'
        ).sum(:debit)
        @customer_credit_date = LedgerBook.joins(:sys_user).where.not('sys_users.user_group': %w[Both Supplier]).where(created_at: @created_at_gteq&.to_date&.beginning_of_day..@created_at_lteq&.to_date&.end_of_day).where('credit>0').ransack(params[:q]).result.group(
          'sys_users.name', 'created_at'
        ).sum(:credit)
        @supplier_credit_date = LedgerBook.joins(:sys_user).where('sys_users.user_group': %w[Both Supplier]).where(created_at: @created_at_gteq&.to_date&.beginning_of_day..@created_at_lteq&.to_date&.end_of_day).where('credit>0').ransack(params[:q]).result.group(
          'sys_users.name', 'created_at'
        ).sum(:credit)

        @account_credit = Payment.excluding_bill_accounts.joins(:account).where(
          paymentable_type: Payment::LEDGER_SOURCE_TYPES, created_at: @created_at_gteq&.to_date&.beginning_of_day..@created_at_lteq&.to_date&.end_of_day
        ).group('accounts.title').sum(:credit)
        @account_debit = Payment.excluding_bill_accounts.joins(:account).where(
          paymentable_type: Payment::LEDGER_SOURCE_TYPES, created_at: @created_at_gteq&.to_date&.beginning_of_day..@created_at_lteq&.to_date&.end_of_day
        ).group('accounts.title').sum(:debit)
      else
        @customer_debit = LedgerBook.joins(:sys_user).where.not('sys_users.user_group': %w[Both
                                                                                           Supplier]).where(created_at: @created_at_gteq&.to_date&.beginning_of_day..@created_at_lteq&.to_date&.end_of_day).where('debit>0').ransack.result.group('sys_users.name').sum(:debit)
        @supplier_debit = LedgerBook.joins(:sys_user).where('sys_users.user_group': %w[Both
                                                                                       Supplier]).where(created_at: @created_at_gteq&.to_date&.beginning_of_day..@created_at_lteq&.to_date&.end_of_day).where('debit>0').ransack.result.group('sys_users.name').sum(:debit)
        @customer_credit = LedgerBook.joins(:sys_user).where.not('sys_users.user_group': %w[Both
                                                                                            Supplier]).where('credit>0').ransack(params[:q]).result.group('sys_users.name').sum(:credit)
        @supplier_credit = LedgerBook.joins(:sys_user).where('sys_users.user_group': %w[Both
                                                                                        Supplier]).where('credit>0').ransack(params[:q]).result.group('sys_users.name').sum(:credit)

        @customer_debit = LedgerBook.joins(:sys_user).where.not('sys_users.user_group': %w[Both Supplier]).where(created_at: @created_at_gteq&.to_date&.beginning_of_day..@created_at_lteq&.to_date&.end_of_day).where('debit>0').ransack.result.group(
          'sys_users.name', 'created_at'
        ).sum(:debit)
        @supplier_debit = LedgerBook.joins(:sys_user).where('sys_users.user_group': %w[Both Supplier]).where(created_at: @created_at_gteq&.to_date&.beginning_of_day..@created_at_lteq&.to_date&.end_of_day).where('debit>0').ransack.result.group(
          'sys_users.name', 'created_at'
        ).sum(:debit)
        @customer_credit = LedgerBook.joins(:sys_user).where.not('sys_users.user_group': %w[Both Supplier]).where('credit>0').ransack.result.group(
          'sys_users.name', 'created_at'
        ).sum(:credit)
        @supplier_credit = LedgerBook.joins(:sys_user).where('sys_users.user_group': %w[Both Supplier]).where('credit>0').ransack.result.group(
          'sys_users.name', 'created_at'
        ).sum(:credit)

        @account_credit = Payment.excluding_bill_accounts.joins(:account).where(
          paymentable_type: Payment::LEDGER_SOURCE_TYPES, created_at: @created_at_gteq&.to_date&.beginning_of_day..@created_at_lteq&.to_date&.end_of_day
        ).group('accounts.title').sum(:credit)
        @account_debit = Payment.excluding_bill_accounts.joins(:account).where(
          paymentable_type: Payment::LEDGER_SOURCE_TYPES, created_at: @created_at_gteq&.to_date&.beginning_of_day..@created_at_lteq&.to_date&.end_of_day
        ).group('accounts.title').sum(:debit)
      end
      if params[:submit_debit_csv].present?
        csv_data = debit_csv
        request.format = 'csv'
        respond_to do |format|
          format.html
          format.csv { send_data csv_data, filename: "Users - #{Date.today}.csv" }
        end
      else
        request.format = 'pdf'
        respond_to do |format|
          format.html
          format.pdf do
            render pdf: 'index_staff_wise',
                   layout: 'pdf.html',
                   page_size: 'A4',
                   margin_top: '0',
                   margin_right: '0',
                   margin_bottom: '0',
                   margin_left: '0',
                   encoding: 'UTF-8',
                   footer: { # optional, use 'pdf_plain' for a pdf_plain.html.pdf.erb file, defaults to main layout
                     right: '[page] of [topage]'
                   },
                   show_as_html: (params[:debug].present? || false)
          end
        end
      end

    elsif params[:submit_credit].present? or params[:submit_credit_csv].present?
      if params[:q].present?
        @customer_debit = LedgerBook.joins(:sys_user).where.not('sys_users.user_group': %w[Both
                                                                                           Supplier]).where('debit>0').ransack(params[:q]).result.group('sys_users.name').sum(:debit)
        @supplier_debit = LedgerBook.joins(:sys_user).where('sys_users.user_group': %w[Both
                                                                                       Supplier]).where('debit>0').ransack(params[:q]).result.group('sys_users.name').sum(:debit)
        @customer_credit = LedgerBook.joins(:sys_user).where.not('sys_users.user_group': %w[Both
                                                                                            Supplier]).where(created_at: @created_at_gteq&.to_date&.beginning_of_day..@created_at_lteq&.to_date&.end_of_day).where('credit>0').ransack(params[:q]).result.group('sys_users.name').sum(:credit)
        @supplier_credit = LedgerBook.joins(:sys_user).where('sys_users.user_group': %w[Both
                                                                                        Supplier]).where(created_at: @created_at_gteq&.to_date&.beginning_of_day..@created_at_lteq&.to_date&.end_of_day).where('credit>0').ransack(params[:q]).result.group('sys_users.name').sum(:credit)
        @credit = LedgerBook.joins(:sys_user).ransack(params[:q]).result.group('sys_users.name').sum(:credit)

        @customer_debit_date = LedgerBook.joins(:sys_user).where.not('sys_users.user_group': %w[Both Supplier]).where('debit>0').ransack(params[:q]).result.group(
          'sys_users.name', 'created_at'
        ).sum(:debit)
        @supplier_debit_date = LedgerBook.joins(:sys_user).where('sys_users.user_group': %w[Both Supplier]).where('debit>0').ransack(params[:q]).result.group(
          'sys_users.name', 'created_at'
        ).sum(:debit)
        @customer_credit_date = LedgerBook.joins(:sys_user).where.not('sys_users.user_group': %w[Both Supplier]).where(created_at: @created_at_gteq&.to_date&.beginning_of_day..@created_at_lteq&.to_date&.end_of_day).where('credit>0').ransack(params[:q]).result.group(
          'sys_users.name', 'created_at'
        ).sum(:credit)
        @supplier_credit_date = LedgerBook.joins(:sys_user).where('sys_users.user_group': %w[Both Supplier]).where(created_at: @created_at_gteq&.to_date&.beginning_of_day..@created_at_lteq&.to_date&.end_of_day).where('credit>0').ransack(params[:q]).result.group(
          'sys_users.name', 'created_at'
        ).sum(:credit)

      else
        @customer_debit = LedgerBook.joins(:sys_user).where.not('sys_users.user_group': %w[Both
                                                                                           Supplier]).where(created_at: @created_at_gteq&.to_date&.beginning_of_day..@created_at_lteq&.to_date&.end_of_day).where('debit>0').ransack.result.group('sys_users.name').sum(:debit)
        @supplier_debit = LedgerBook.joins(:sys_user).where('sys_users.user_group': %w[Both
                                                                                       Supplier]).where(created_at: @created_at_gteq&.to_date&.beginning_of_day..@created_at_lteq&.to_date&.end_of_day).where('debit>0').ransack.result.group('sys_users.name').sum(:debit)
        @customer_credit = LedgerBook.joins(:sys_user).where.not('sys_users.user_group': %w[Both
                                                                                            Supplier]).where('credit>0').ransack.result.group('sys_users.name').sum(:credit)
        @supplier_credit = LedgerBook.joins(:sys_user).where('sys_users.user_group': %w[Both
                                                                                        Supplier]).where('credit>0').ransack.result.group('sys_users.name').sum(:credit)
        @credit = LedgerBook.joins(:sys_user).where(created_at: @created_at_gteq&.to_date&.beginning_of_day..@created_at_lteq&.to_date&.end_of_day).ransack.result.group('sys_users.name').sum(:credit)

        @customer_debit_date = LedgerBook.joins(:sys_user).where.not('sys_users.user_group': %w[Both Supplier]).where(created_at: @created_at_gteq&.to_date&.beginning_of_day..@created_at_lteq&.to_date&.end_of_day).where('debit>0').ransack.result.group(
          'sys_users.name', 'created_at'
        ).sum(:debit)
        @supplier_debit_date = LedgerBook.joins(:sys_user).where('sys_users.user_group': %w[Both Supplier]).where(created_at: @created_at_gteq&.to_date&.beginning_of_day..@created_at_lteq&.to_date&.end_of_day).where('debit>0').ransack.result.group(
          'sys_users.name', 'created_at'
        ).sum(:debit)
        @customer_credit_date = LedgerBook.joins(:sys_user).where.not('sys_users.user_group': %w[Both Supplier]).where('credit>0').ransack.result.group(
          'sys_users.name', 'created_at'
        ).sum(:credit)
        @supplier_credit_date = LedgerBook.joins(:sys_user).where('sys_users.user_group': %w[Both Supplier]).where('credit>0').ransack.result.group(
          'sys_users.name', 'created_at'
        ).sum(:credit)
      end
      if params[:submit_credit_csv].present?
        csv_data = credit_csv
        request.format = 'csv'
        respond_to do |format|
          format.html
          format.csv { send_data csv_data, filename: "Users - #{Date.today}.csv" }
        end
      else
        request.format = 'pdf'
        respond_to do |format|
          format.html
          format.pdf do
            render pdf: 'index_staff_wise',
                   layout: 'pdf.html',
                   page_size: 'A4',
                   margin_top: '0',
                   margin_right: '0',
                   margin_bottom: '0',
                   margin_left: '0',
                   encoding: 'UTF-8',
                   footer: { # optional, use 'pdf_plain' for a pdf_plain.html.pdf.erb file, defaults to main layout
                     right: '[page] of [topage]'
                   },
                   show_as_html: (params[:debug].present? || false)
          end
        end
      end

    end

    if @q.result.count > 0
      @q.sorts = ['created_at desc', 'id desc'] if @q.sorts.empty?
    end
    @ledger_books = @q.result.page(params[:page])
    
    if params.dig(:q, :sys_user_id_eq).present? && params.dig(:q, :created_at_gteq).present? && @q.result.blank?
      sys_id = params[:q][:sys_user_id_eq]
      sys_date = params[:q][:created_at_gteq]
      @total_b = LedgerBook.where('created_at < ? AND sys_user_id = ?', sys_date, sys_id).order('created_at asc', 'id asc').last&.balance.to_f
    end
    if params[:ledger_book_asc_op].present?
      @ledger_books = @q.result.reorder('created_at asc', 'id asc')
      print_pdf("ASC-OP-LedgerBook -" + @created_at_gteq.to_s + ' to ' + @created_at_lteq.to_s, 'pdf.html', 'A4')
    elsif params[:ledger_book_desc_op]
      @ledger_books = @q.result.reorder('created_at desc', 'id desc')
      print_pdf("DESC-OP-LedgerBook -" + @created_at_gteq.to_s + ' to ' + @created_at_lteq.to_s, 'pdf.html', 'A4')
    end

    if params[:desc_email].present? or params[:asc_email].present?
      @pos_setting = PosSetting.first
      subject = "#{@pos_setting.display_name} - Ledger book"
      email = current_user.superAdmin.email_to.present? ? current_user.superAdmin.email_to : 'info@munshionclick.com'
      pdf = [[@pdf_index, 'Ledger_book']]
      ReportMailer.new_report_email(pdf, subject, email, '').deliver
      return redirect_to ledger_books_path
    end

    ledger_book_analytics

  end

  # GET /ledger_books/1
  # GET /ledger_books/1.json
  def show
    request.format = 'pdf'
    respond_to do |format|
      format.html
      format.pdf do
        render pdf: 'index_staff_wise',
               layout: 'pdf.html',
               page_size: 'A4',
               margin_top: '0',
               margin_right: '0',
               margin_bottom: '0',
               margin_left: '0',
               encoding: 'UTF-8',
               footer: { # optional, use 'pdf_plain' for a pdf_plain.html.pdf.erb file, defaults to main layout
                 right: '[page] of [topage]'
               },
               show_as_html: (params[:debug].present? || false)
      end
    end
  end

  # GET /ledger_books/new
  def new
    @suppliers = SysUser.all
    @customers = SysUser.where.not(user_group: %w[Supplier Both])
    # @ledger_book = LedgerBook.new
    @ledger_book = LedgerBook.new(
      purchase_sale_detail_id: params[:purchase_sale_detail_id],
      sys_user_id: params[:sys_user_id],
      debit: params[:debit],
      bank_detail: params[:comment]
    )
    @accounts = Account.all
    @account = current_user.user_account
  end

  # GET /ledger_books/1/edit
  def edit
    @customers = SysUser.all
    @accounts = Account.all
    @sys_users = SysUser.all
  end

  # POST /ledger_books
  # POST /ledger_books.json
  def create
    @pos_setting = PosSetting.last
    @ledger_book = LedgerBook.new(ledger_book_params)
    if ledger_book_params[:status].present?
      @ledger_book_debit = LedgerBook.new(ledger_book_params)
      @ledger_book_debit.sys_user_id = @ledger_book_debit.status
      @ledger_book_debit.credit = nil
      if @pos_setting&.extra_settings&.try(:[], 'max_credit_lb').present? || @pos_setting&.extra_settings&.try(:[], 'max_debit_lb').present?
        if @pos_setting&.extra_settings&.try(:[], 'max_debit_lb') < @ledger_book.credit
          @ledger_book_debit.max_debit = @ledger_book.credit
          @ledger_book_debit.debit = 0
        else
          @ledger_book_debit.debit = @ledger_book.credit
        end
      else
        @ledger_book_debit.debit = @ledger_book.credit
      end
      @ledger_book_debit.comment = @ledger_book_debit.sys_user.name + ' Transfer ' + @ledger_book.credit.to_s + ' To ' + @ledger_book.sys_user.name + ' | ' + @ledger_book.comment
      @ledger_book.comment = @ledger_book.sys_user.name + ' Received ' + @ledger_book.credit.to_s + ' From ' + @ledger_book_debit.sys_user.name + ' | ' + @ledger_book.comment
      balance_debit = if LedgerBook.where(sys_user_id: ledger_book_params[:status]).present?
                        LedgerBook.where(sys_user_id: ledger_book_params[:status]).last.balance
                      else
                        (SysUser.find(ledger_book_params[:status]).present? ? SysUser.find(ledger_book_params[:status]).opening_balance : 0)
                      end
      balance_debit = (balance_debit.to_i - ledger_book_params[:credit].to_i) + ledger_book_params[:debit].to_i

      @ledger_book_debit.balance = balance_debit if !(@ledger_book_debit.max_credit.present? || @ledger_book_debit.max_debit.present?)
      @ledger_book_debit.status = ''
      if @ledger_book_debit.save!
        if !(@ledger_book_debit.max_credit.present? || @ledger_book_debit.max_debit.present?)
          @ledger_book_debit.payments.create(account_id: @ledger_book_debit.account_id, debit: @ledger_book.credit,
                                             credit: nil, comment: 'Supplier/Both Payment | ')
        end

      end
    else
      @ledger_book.comment = ledger_book_params[:comment] + ' || ' + ledger_book_params['created_at(3i)'] + '/' + ledger_book_params['created_at(2i)'] + '/' + ledger_book_params['created_at(1i)']
    end

    if @pos_setting&.extra_settings&.try(:[], 'max_credit_lb').present? || @pos_setting&.extra_settings&.try(:[], 'max_debit_lb').present?
      pos_credit_value = @pos_setting&.extra_settings&.fetch('max_credit_lb', 0).to_i
      pos_debit_value = @pos_setting&.extra_settings&.fetch('max_debit_lb', 0).to_i

      @ledger_book.max_credit = @ledger_book.credit if @ledger_book.credit.to_i >= pos_credit_value
      @ledger_book.max_debit = @ledger_book.debit if @ledger_book.debit.to_i >= pos_debit_value

      @ledger_book.credit = 0 if @ledger_book.credit.to_i >= pos_credit_value
      @ledger_book.debit = 0 if @ledger_book.debit.to_i >= pos_debit_value
    end

    balance = if LedgerBook.where(sys_user_id: ledger_book_params[:sys_user_id]).present?
                LedgerBook.where(sys_user_id: ledger_book_params[:sys_user_id]).last.balance
              else
                (SysUser.find(ledger_book_params[:sys_user_id]).present? ? SysUser.find(ledger_book_params[:sys_user_id]).opening_balance : 0)
              end
    balance = (balance.to_i + ledger_book_params[:credit].to_i) - ledger_book_params[:debit].to_i
    @ledger_book.status = ''
    @ledger_book.balance = balance if !(@ledger_book.max_credit.present? || @ledger_book.max_debit.present?)
    respond_to do |format|
      if @ledger_book.save
        if PosSetting.last&.extra_settings&.try(:[], 'ledger_date_adjusted').present?
          UserLedgerBookJob.perform_later(current_user.superAdmin&.company_type, @ledger_book.sys_user_id)
        end
        if ledger_book_params[:status].present? && @ledger_book_debit
          @ledger_book_debit.update(transfer_entry_id: @ledger_book.id)
          @ledger_book.update(transfer_entry_id: @ledger_book_debit.id)
        end
        if !(@ledger_book.max_credit.present? || @ledger_book.max_debit.present?)
          @ledger_book.modify_account_balance
          @ledger_book.update(updated_at: @ledger_book.created_at)
        end
        PaymentBalanceJob.set(wait: 1.minutes).perform_later(current_user.superAdmin.company_type)
        @phone = @ledger_book&.sys_user&.contact&.phone_with_comma
        if @pos_setting.sms_templates.present? && @phone.present?
          if @pos_setting.sms_templates['user_new_ledger_credit'].present? && @ledger_book.credit.to_f > 0
            send_sms(@ledger_book.sys_user&.contact&.phone_with_comma,
                     @pos_setting.sms_templates['user_new_ledger_credit'], '', '')
          end
          if @pos_setting.sms_templates['user_new_ledger_debit'].present? && @ledger_book.debit.to_f > 0
            send_sms(@ledger_book.sys_user&.contact&.phone_with_comma, @pos_setting.sms_templates['user_new_ledger_debit'],
                     '', '')
          end
        end
        if @pos_setting_sys_type == 'mobileshop'
          @suppliers = SysUser.all
          @customers = SysUser.where.not(user_group: %w[Supplier Both])
          format.html { redirect_to ledger_books_path, notice: 'Ledger book was successfully created.' }
        else
          format.html { redirect_to get_request_referrer, notice: 'Ledger book was successfully created.' }
        end
        format.json { render :show, status: :created, location: @ledger_book }
        if params[:commit] == 'Save with Print'
          request.format = 'pdf'
          format.pdf do
            render pdf: 'Sale-Order',
                   layout: 'pdf.html',
                   page_size: 'A8',
                   margin_top: '0',
                   margin_right: '0',
                   margin_bottom: '0',
                   margin_left: '0',
                   encoding: 'UTF-8',
                   show_as_html: true
          end
        end
      else
        format.html { render :new }
        format.json { render json: @ledger_book.errors, status: :unprocessable_entity }
      end
    end
  end

  # PATCH/PUT /ledger_books/1
  # PATCH/PUT /ledger_books/1.json
  def update
    respond_to do |format|
      if @ledger_book.update(ledger_book_params)
        update_transfer_entry if params.dig(:ledger_book, :status)
        UserLedgerBookJob.perform_later(current_user.superAdmin.company_type, @ledger_book.sys_user_id)
        AccountPaymentJob.perform_later(current_user.superAdmin.company_type, @ledger_book.account_id)
        @ledger_book.update_account_balance
        format.html { redirect_to get_request_referrer, notice: 'Ledger book was successfully updated.' }
        format.json { render :show, status: :ok, location: @ledger_book }
      else
        format.html { render :edit }
        format.json { render json: @ledger_book.errors, status: :unprocessable_entity }
      end
    end
  end

  # DELETE /ledger_books/1
  # DELETE /ledger_books/1.json
  def destroy
    @sys_user = @ledger_book.sys_user
    @account = @ledger_book.account
    @ledger_book.destroy
    UserLedgerBookJob.perform_later(current_user.superAdmin.company_type, @sys_user&.id)
    AccountPaymentJob.perform_later(current_user.superAdmin.company_type, @account&.id)
    respond_to do |format|
      format.html { redirect_to request.referrer, notice: 'Ledger book was successfully destroyed.' }
      format.json { head :no_content }
      format.js { flash.now[:notice] = 'Ledger book was successfully destroyed.' }
    end
  end

  def combine_ledger
    @start_date = Date.today.beginning_of_month
    @end_date = Date.today.end_of_day
    if params.dig(:q, :created_at_gteq).present? || params.dig(:q, :created_at_lteq).present?
      @start_date = params[:q][:created_at_gteq]
      params[:q][:created_at_lteq] = params[:q][:created_at_lteq].to_date.end_of_day
      @end_date = params[:q][:created_at_lteq]
      @q = PurchaseSaleDetail.order('created_at ASC').ransack(params[:q])
    else
      @q = PurchaseSaleDetail.where(created_at: @start_date..@end_date).order('created_at ASC').ransack(params[:q])
    end
    @purchase_sale_details = @q.result
    @sys_users = SysUser.all
    @grouped_quantities = PurchaseSaleDetail.joins(:purchase_sale_items).group(:id).sum(:size_9)
    download_pdf_for_combine_ledger_book if params[:pdf]

  end

  def combine_ledger_with_items
    @start_date = Date.today.beginning_of_month
    @end_date = Date.today.end_of_day
    if params.dig(:q, :created_at_gteq).present? || params.dig(:q, :created_at_lteq).present?
      @start_date = params[:q][:created_at_gteq]
      params[:q][:created_at_lteq] = params[:q][:created_at_lteq].to_date.end_of_day
      @end_date = params[:q][:created_at_lteq]    
      @q = PurchaseSaleItem.joins(:purchase_sale_detail).where('purchase_sale_details.transaction_type':"InWard").order('purchase_sale_details.created_at ASC').ransack(params[:q])
      @p = PurchaseSaleItem.joins(:purchase_sale_detail).where('purchase_sale_details.transaction_type':"OutWard").order('purchase_sale_details.created_at ASC').ransack(params[:q])
    else
      @q = PurchaseSaleItem.joins(:purchase_sale_detail).where('purchase_sale_details.transaction_type':"InWard",'purchase_sale_details.created_at': @start_date..@end_date).order('purchase_sale_details.created_at ASC').ransack(params[:q])
      @p = PurchaseSaleItem.joins(:purchase_sale_detail).where('purchase_sale_details.transaction_type':"OutWard",'purchase_sale_details.created_at': @start_date..@end_date).order('purchase_sale_details.created_at ASC').ransack(params[:q])
    end
    @inward = @q.result
    @outward = @p.result

    # How many inward receipts share each cold-storage key (product+marka+challan).
    # Keys with >1 receipt need outwards split per receipt via inward_date;
    # single-receipt keys keep the legacy "all matching outwards" behaviour.
    # Grouped in Ruby through .cold_storage_key so the keys match what the views
    # look up. A SQL GROUP BY would fold casing variants of a marka into one
    # arbitrary key, leaving the other spelling unmatched here.
    #
    # Count across ALL of the selected customer's inward receipts, not just the
    # ones inside the chosen date window. If we counted only the filtered @inward,
    # a range that hides one of two receipts sharing a key would drop the count to
    # 1, send #outwards_for_inward down its legacy "return every matching outward"
    # branch, and leak another receipt's outwards onto the visible one — making the
    # Out Qty change depending on the date filter. Scoped to the selected customer
    # so keys shared across customers don't inflate each other's counts.
    sys_user_id = params.dig(:q, :purchase_sale_detail_sys_user_id_eq)
    receipt_count_scope = PurchaseSaleItem.joins(:purchase_sale_detail)
                                          .where(purchase_sale_details: { transaction_type: "InWard" })
    receipt_count_scope = receipt_count_scope.where(purchase_sale_details: { sys_user_id: sys_user_id }) if sys_user_id.present?
    @inward_receipt_counts = Hash.new(0)
    receipt_count_scope.reorder(nil).pluck(:product_id, :size_13, :size_10).each do |key|
      @inward_receipt_counts[PurchaseSaleItem.cold_storage_key(*key)] += 1
    end

    @sys_users = SysUser.all
    @grouped_quantities = PurchaseSaleDetail.joins(:purchase_sale_items).ransack(params[:q]).result.group(:id).sum(:size_9)
    download_pdf_for_combine_ledger_book_with_items if params[:pdf]
    download_pdf_for_combine_ledger_book_with_items_with_bill if params[:pdfbill]

  end

  # Pending Bills: inward cold-storage records fully cleared (stored balance_qty == 0)
  # that do not yet have a real (non-max) debit/credit ledger entry (bill).
  # Shows all data by default; filterable by customer name and by a date window
  # (came in on/after "From In Date" and went out on/before "To Out Date").
  def pending_bills
    @sys_users = SysUser.all

    base = PurchaseSaleItem.joins(:purchase_sale_detail)
                           .where(purchase_sale_details: { transaction_type: 'InWard' })
                           .where(balance_qty: 0)

    # include the whole end day for the Out-date upper bound
    if params.dig(:q, :closed_date_lteq).present?
      params[:q][:closed_date_lteq] = params[:q][:closed_date_lteq].to_date.end_of_day
    end

    @q = base.ransack(params[:q])

    # a "bill" exists = a non-placeholder ledger row with a real debit/credit for this record
    billed = LedgerBook.where(max_credit: nil, max_debit: nil)
                       .where('credit IS NOT NULL AND credit != 0 OR debit IS NOT NULL AND debit != 0')
                       .where('ledger_books.purchase_sale_detail_id = purchase_sale_items.purchase_sale_detail_id')

    scope = @q.result.where('NOT EXISTS (?)', billed.select('1'))

    # full-set aggregates (for the summary tiles / totals), independent of the page
    @total_count    = scope.count
    @total_in_qty   = scope.sum(:quantity).to_f
    @customer_count = scope.distinct.count('purchase_sale_details.sys_user_id')

    @per_page = (params[:per].presence || 100).to_i
    @pending_items = scope.includes(:product, purchase_sale_detail: :sys_user)
                          .order('purchase_sale_details.created_at DESC')
                          .page(params[:page]).per(@per_page)
  end

  def update_mazdoori_rent
    outward_ids = params[:outward_ids]
    thakadar_mazdoori = params[:thakadar_mazdoori]
    rent_pandri = params[:rent_pandri]
    product_id = params[:product_id]

    if outward_ids.present? && product_id.present?
      PurchaseSaleItem.where(id: outward_ids, product_id: product_id).update_all(
        thakadar_mazdoori: thakadar_mazdoori,
        rent_pandri: rent_pandri
      )
      flash[:notice] = "Thakadar Mazdoori and Rent Pandri updated successfully."
    else
      flash[:alert] = "No records found to update."
    end

    redirect_back(fallback_location: combine_ledger_with_items_ledger_books_path)
  end

  def show_combine_ledger_with_items

    @start_date = (Date.today-731).beginning_of_day
    @end_date = Date.today.end_of_day
    @inward = PurchaseSaleDetail.find(params[:id])
    @marka = params[:marka]
    @outward = Hash.new
    @inward.purchase_sale_items.each do |psi|
      @outward[psi.id] = PurchaseSaleItem.joins(:purchase_sale_detail).where(size_13:psi.size_13,product_id: psi.product_id,size_10:psi.size_10,'purchase_sale_details.transaction_type':"OutWard",'purchase_sale_details.created_at': @start_date..@end_date,'purchase_sale_details.sys_user_id': @inward.sys_user_id)
    end

    @ledgerbook = LedgerBook.where(purchase_sale_detail_id: @inward.id)
    @ledgerbook_id = @ledgerbook.where(max_credit: nil, max_debit: nil)
                                .where('credit IS NOT NULL AND credit != 0 OR debit IS NOT NULL AND debit != 0')
                                .first&.id

    request.format = 'pdf'
    respond_to do |format|
      format.html
      format.pdf do
        template = params[:monthly].present? ?
          'ledger_books/show_combine_ledger_with_items_monthly' :
          'ledger_books/show_combine_ledger_with_items'
        render pdf: 'index_staff_wise',
               template: template,
               layout: 'pdf.html',
               page_size: 'A4',
               margin_top: '0',
               margin_right: '0',
               margin_bottom: '0',
               margin_left: '0',
               encoding: 'UTF-8',
               footer: { # optional, use 'pdf_plain' for a pdf_plain.html.pdf.erb file, defaults to main layout
                 right: '[page] of [topage]'
               },
               show_as_html: (params[:debug].present? || false)
      end
    end
  end
  def transfer
    @ledger_book = LedgerBook.new
    @sys_users = SysUser.all
    @accounts = Account.all
  end

  def view_history
    @start_date = Date.today.beginning_of_month
    @end_date = Date.today.end_of_month
    if params[:q].present?
      @start_date = params[:q][:created_at_gteq] if params[:q][:created_at_gteq].present?
      @end_date = params[:q][:created_at_lteq] if params[:q][:created_at_lteq].present?
      @item_id = params[:q][:item_id_eq] if params[:q][:item_id_eq].present?
    end
    @event = %w[create update destroy]
    @q = PaperTrail::Version.where(item_type: 'ledgerbook').order('created_at desc').includes(:item).ransack(params[:q])
    @ledger_book_logs = @q.result.page(params[:page])
    download_logs_pdf_file if params[:pdf]
    respond_to do |format|
      format.js
      format.pdf
    end
  end

  # Posts the account payment a Trial Balance line should have posted itself.
  def create_payment
    create_missing_payment(@ledger_book,
                           comment: 'User LedgerBook Payment',
                           fallback: ledger_books_path(tab: TrialBalanceTab::TAB))
  end

  def ledger_credit_debit_report
    @today_debit_total = @q.result.where(created_at: Time.current.all_day).sum(:debit).to_f.round(2)
    @today_credit_total = @q.result.where(created_at: Time.current.all_day).sum(:credit).to_f.round(2)
    @ledger_debit_count = @q.result.where(created_at: Time.current.all_day).count(:debit)
    @ledger_credit_count = @q.result.where(created_at: Time.current.all_day).count(:credit)
    @monthly_debit_ledger = @q.result.where(created_at: Time.current.all_month).sum(:debit).to_f.round(2)
    @monthly_credit_ledger = @q.result.where(created_at: Time.current.all_month).sum(:credit).to_f.round(2)
    @yearly_debit_ledger = @q.result.where(created_at: Time.current.all_year).sum(:debit).to_f.round(2)
    @yearly_credit_ledger = @q.result.where(created_at: Time.current.all_year).sum(:credit).to_f.round(2)
    @yearly_debit_count_ledger = @q.result.where(created_at: Time.current.all_year).count(:debit)
    @yearly_credit_count_ledger = @q.result.where(created_at: Time.current.all_year).count(:credit)
    @yearly_report_ledger = @yearly_debit_ledger + @yearly_credit_ledger
  end

  def products_sale_purchase_data(sys_user_id)
    @products_sale = Sale.joins(sale_items: :product).where(kind: 'Sale', 'sale_items.purchase_sale_type': 'Sale_type').where(
      sys_user_id: sys_user_id, created_at: @created_at_gteq&.to_date&.beginning_of_day..@created_at_lteq&.to_date&.end_of_day, kind: 'Sale'
    ).group(:title).sum(:total_sale_price)
    @products_count = Sale.joins(sale_items: :product).where(kind: 'Sale', 'sale_items.purchase_sale_type': 'Sale_type').where(
      sys_user_id: sys_user_id, created_at: @created_at_gteq&.to_date&.beginning_of_day..@created_at_lteq&.to_date&.end_of_day, kind: 'Sale'
    ).group(:title).sum('sale_items.quantity')

    @products_sale_return = Sale.joins(sale_items: :product).where(kind: 'Sale', 'sale_items.purchase_sale_type': 'Return_type').where(
      sys_user_id: sys_user_id, created_at: @created_at_gteq&.to_date&.beginning_of_day..@created_at_lteq&.to_date&.end_of_day, kind: 'Sale'
    ).group(:title).sum(:total_sale_price)
    @products_count_return = Sale.joins(sale_items: :product).where(kind: 'Sale', 'sale_items.purchase_sale_type': 'Return_type').where(
      sys_user_id: sys_user_id, created_at: @created_at_gteq&.to_date&.beginning_of_day..@created_at_lteq&.to_date&.end_of_day, kind: 'Sale'
    ).group(:title).sum('sale_items.quantity')

    @products_purchase_count = Purchase.joins(purchase_items: :product).where(kind: 'Purchase').where(
      sys_user_id: sys_user_id, created_at: @created_at_gteq&.to_date&.beginning_of_day..@created_at_lteq&.to_date&.end_of_day, kind: 'Purchase'
    ).group(:title).sum('purchase_items.quantity')

    # raw products sales/purchases/returns
    @raw_products_sale = Sale.joins(sale_items: :item).where(kind: 'Sale', 'sale_items.purchase_sale_type': 'Sale_type').where(
      sys_user_id: sys_user_id, created_at: @created_at_gteq&.to_date&.beginning_of_day..@created_at_lteq&.to_date&.end_of_day, kind: 'Sale'
    ).group(:title).sum(:total_sale_price)
    @raw_products_count = Sale.joins(sale_items: :item).where(kind: 'Sale', 'sale_items.purchase_sale_type': 'Sale_type').where(
      sys_user_id: sys_user_id, created_at: @created_at_gteq&.to_date&.beginning_of_day..@created_at_lteq&.to_date&.end_of_day, kind: 'Sale'
    ).group(:title).sum('sale_items.quantity')

    @raw_products_sale_return = Sale.joins(sale_items: :item).where(kind: 'Sale', 'sale_items.purchase_sale_type': 'Return_type').where(
      sys_user_id: sys_user_id, created_at: @created_at_gteq&.to_date&.beginning_of_day..@created_at_lteq&.to_date&.end_of_day, kind: 'Sale'
    ).group(:title).sum(:total_sale_price)
    @raw_products_count_return = Sale.joins(sale_items: :item).where(kind: 'Sale', 'sale_items.purchase_sale_type': 'Return_type').where(
      sys_user_id: sys_user_id, created_at: @created_at_gteq&.to_date&.beginning_of_day..@created_at_lteq&.to_date&.end_of_day, kind: 'Sale'
    ).group(:title).sum('sale_items.quantity')

    @raw_products_sale_total = Sale.joins(sale_items: :item).where(kind: 'Sale', 'sale_items.purchase_sale_type': 'Sale_type').where(
      sys_user_id: sys_user_id, created_at: @created_at_gteq&.to_date&.beginning_of_day..@created_at_lteq&.to_date&.end_of_day, kind: 'Sale'
    ).sum(:total_sale_price)
    @raw_products_purchase_count = Purchase.joins(purchase_items: :item).where(kind: 'Purchase').where(
      sys_user_id: sys_user_id, created_at: @created_at_gteq&.to_date&.beginning_of_day..@created_at_lteq&.to_date&.end_of_day, kind: 'Purchase'
    ).group(:title).sum('purchase_items.quantity')
  end

  private

  # Use callbacks to share common setup or constraints between actions.
  def leave_retired_cold_storage_screen
    path = begin
      v2_route("v2_#{@pos_setting_sys_type_downcase}_cold_storage_inwards_path")
    rescue NoMethodError
      ledger_books_path
    end
    redirect_to path, alert: ('This screen has been replaced; nothing was saved.' unless request.get?)
  end

  # One saved before the user's history limit is refused (HistoryAccess).
  def set_ledger_book
    @ledger_book = LedgerBook.find(params[:id])
    refuse_history_access unless history_visible?(@ledger_book)
  end

  def load_ledger_trial_balance
    @tb_parties = @ledger_searchs
    @tb_accounts = Account.all
    load_trial_balance(LedgerBook,
                       default_range: [@created_at_gteq, @created_at_lteq],
                       per_page: @custom_pagination)
  end

  def download_pdf_for_combine_ledger_book
    generate_pdf(@purchase_sale_details, "Combine-Ledger-Book-#{@purchase_sale_details.count}-#{DateTime.now.strftime('%d-%m-%Y-%H-%M')}",
             'pdf.html', 'A4', false, 'ledger_books/combine_ledger.pdf.erb')
  end
  def download_pdf_for_combine_ledger_book_with_items
    generate_pdf(@purchase_sale_details, "Combine-Ledger-Book-#{@inward.count}-#{DateTime.now.strftime('%d-%m-%Y-%H-%M')}",
             'pdf.html', 'A4', false, 'ledger_books/combine_ledger_with_items.pdf.erb')
  end
  def download_pdf_for_combine_ledger_book_with_items_with_bill
    generate_pdf(@purchase_sale_details, "Combine-Ledger-Book-#{@inward.count}-#{DateTime.now.strftime('%d-%m-%Y-%H-%M')}",
             'pdf.html', 'A4', false, 'ledger_books/combine_ledger_with_items_with_bill.pdf.erb')
  end

  def download_logs_pdf_file
    sort_logs_data
    generate_pdf(@sorted_data.as_json, "Ledger-Total-#{@sorted_data.count}-#{DateTime.now.strftime('%d-%m-%Y-%H-%M')}",
                 'pdf.html', @pdf_page_size, @html_pdf, 'ledger_books/logs.pdf.erb')
  end
   
  # Never trust parameters from the scary internet, only allow the white list through.
  def ledger_book_params
    params.require(:ledger_book).permit(:sys_user_id, :debit, :credit, :max_credit, :max_debit, :balance, :comment, :created_at, :account_id,
                                        :status, :bank_detail, :purchase_sale_detail_id, images: [])
  end

  def update_transfer_entry
    if @ledger_book.transfer_entry
      linked_ledger = @ledger_book.transfer_entry
      if params.dig(:ledger_book, :credit).present?
        linked_ledger.debit = params.dig(:ledger_book, :credit)
      elsif params.dig(:ledger_book, :debit)
        linked_ledger.credit = params.dig(:ledger_book, :debit)
      end
      linked_ledger.sys_user_id = params.dig(:ledger_book, :status).to_i
      linked_ledger.save
      linked_ledger.update_account_balance
    end
  end

  def createCSV
    csv_data = if params[:submit_form_csv].present? or params[:submit_csv].present? or params[:submit_csv_short].present?
                 asc_csv
               else
                 single_user_ledger
               end
    request.format = 'csv'
    respond_to do |format|
      format.html
      format.csv { send_data csv_data, filename: "Users - #{Date.today}.csv" }
    end
  end
end

def ledger_book_analytics
  @ledger_books_credit = LedgerBook.sum(:credit)
  @ledger_books_debit = LedgerBook.sum(:debit)
  @user_count = []
  @user_count.push(LedgerBook.where('balance > 0').count)
  @user_count.push(LedgerBook.where('balance < 0').count)
  @user_count.push(LedgerBook.where('balance = 0').count)
  @balance_sum = []
  @balance_sum.push(LedgerBook.where('balance > 0').sum(:balance).to_f)
  @balance_sum.push(LedgerBook.where('balance < 0').sum(:balance).to_f)
  @jama_by_date = LedgerBook.group('date(created_at)').where('balance > 0').count(:balance)
  @benam_by_date = LedgerBook.group('date(created_at)').where('balance < 0').count(:balance)
  @nil_by_date = LedgerBook.group('date(created_at)').where('balance = 0').count(:balance)
  @jama_keys = @jama_by_date.keys
  @jama_total = @jama_by_date.values
  @benam_total = @benam_by_date.values
  @nil_total = @nil_by_date.values
  @debit_by_date = LedgerBook.group('date(created_at)').sum(:debit)
  @debit_by_date_sorted = @debit_by_date.map { |a| [a.first, a.last.to_f] }.to_h
  @credit_by_date = LedgerBook.group('date(created_at)').sum(:credit)
  @credit_by_date_sorted = @credit_by_date.map { |a| [a.first, a.last.to_f] }.to_h
  @debit_keys = @debit_by_date_sorted.keys
  @debit_values = @debit_by_date_sorted.values
  @credit_values = @credit_by_date_sorted.values
end