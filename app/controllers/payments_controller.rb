class PaymentsController < ApplicationController
  include PrefillsTransactionDate
	before_action :check_access
  before_action :set_payment, only: [:show, :edit, :update, :destroy, :confirmable_change]

  # GET /payments
  # GET /payments.json
  def index
    @account_ids = Account.where(id: current_user&.extra_settings.try(:[], 'account_ids'))
    @start_date = Date.today.prev_occurring(:thursday)
    @end_date = DateTime.now
    if params[:q].present?
      @title = params[:q][:account_title_cont]
      @start_date = params[:q][:created_at_gteq]
      @end_date = params[:q][:created_at_lteq]
      @transaction_type = params[:q][:transaction_type_eq]
      params[:q][:created_at_lteq] = params[:q][:created_at_lteq].to_date.end_of_day if params[:q][:created_at_lteq].present?
      @q = Payment.excluding_bill_accounts.where(max_credit: nil, max_debit: nil).ransack(params[:q])
    else
      @q = Payment.excluding_bill_accounts.where(created_at: @start_date.to_date.beginning_of_day..@end_date.to_date.end_of_day, max_credit: nil, max_debit: nil).ransack(params[:q])
    end
    if params[:submit_pdf_asc].present? || params[:asc_email].present? || params['2_submit_pdf_asc'].present?
      if @q.result.count > 0
        @q.sorts = ['id asc', 'created_at asc'] if @q.sorts.empty?
      end
    else
      if @q.result.count > 0
        @q.sorts = ['id desc', 'created_at desc'] if @q.sorts.empty?
      end
    end
    @accounts=Account.all
    @payment_all = @q.result

    if params[:submit_pdf].present? || params[:submit_pdf_asc].present? || params['1_submit_pdf'].present? || params['2_submit_pdf_asc'].present?
      request.format = 'pdf'
      @payments = @q.result
      @account = Account.where(id: @payments.pluck(:account_id)).pluck(:title).join(',')
    else
      if @account_ids.present?
        @payments = @q.result.where(account_id: @account_ids).page(params[:page]).per(50)
      else
        @payments = @q.result.page(params[:page]).per(50)
      end
    #  @t_dabit=@payments.sum(:debit)
    end

    if params.dig(:q, :account_id_in).present? && params.dig(:q, :created_at_gteq).present? && @q.result.blank?
      acc_id = params[:q][:account_id_in]
      acc_date = params[:q][:created_at_gteq]
      @total_b = Payment.where('created_at < ?', acc_date).where(account_id: acc_id).last&.amount.to_f
    end
    if params[:asc_email].present? or  params[:desc_email].present? and @q.result.count > 0
      @pdf_index=render_to_string(:pdf => "Asc - Payment",:template => 'payments/index.pdf.erb',:filename => 'Asc - Payments')
    end
    @t_dabit=@payment_all.select('SUM(debit) as sum_debit','SUM(credit) as sum_credit','SUM(credit)-SUM(debit) as mean_sum')
    pdfName = '[' + Account.where(id: @q.result.pluck(:account_id)).pluck(:title).join(' ') + ']'

    if params[:payment_asc_op].present?
      @payments = @q.result.reorder('id asc', 'created_at asc')
      print_pdf("ASC-OP-Payment -" + @start_date.to_s + ' to ' + @end_date.to_s, 'pdf.html', 'A4')
    elsif params[:payment_desc_op]
      @payments = @q.result.reorder('id desc', 'created_at desc')
      print_pdf("DESC-OP-Payment -" + @start_date.to_s + ' to ' + @end_date.to_s, 'pdf.html', 'A4')
    else
      respond_to do |format|
        format.html
        format.pdf do
          render pdf: "#{pdfName}-DayBook+Payment-History -" + @start_date.to_s + ' to ' + @end_date.to_s,
          layout: 'pdf.html',
          page_size: 'A4',
          margin_top: '0',
          margin_right: '0',
          margin_bottom: '0',
          margin_left: '0',
          encoding: "UTF-8",
          footer:  {             # optional, use 'pdf_plain' for a pdf_plain.html.pdf.erb file, defaults to main layout
            right: '[page] of [topage]'},
          show_as_html: (params[:debug].present? || false)
        end
    end
    end

    if params[:desc_email].present? or params[:asc_email].present? and @q.result.count > 0
      @pos_setting=PosSetting.first
      subject = "#{@pos_setting.display_name} - Payment"
      email = current_user.superAdmin.email_to.present? ? current_user.superAdmin.email_to : "info@munshionclick.com"
      pdf=[[@pdf_index,'Payment']]
      ReportMailer.new_report_email(pdf,subject,email,"").deliver
      return redirect_to payments_path
    end
    payment_credit_debit_report
    return unless params[:csv].present?

    csv_file_of_payments(params[:csv])
  end

  def confirm_index
    @start_date = Date.today
    @end_date = DateTime.now
    if params[:q].present?
      @title = params[:q][:account_title_cont]
      @start_date = params[:q][:created_at_gteq]
      @end_date = params[:q][:created_at_lteq]
      params[:q][:created_at_lteq] = params[:q][:created_at_lteq].to_date.end_of_day if params[:q][:created_at_lteq].present?
      @q = Payment.excluding_bill_accounts.where(confirmable: nil).ransack(params[:q])
    else
      @q = Payment.excluding_bill_accounts.where(confirmable: nil).where(created_at: @start_date.to_date.beginning_of_day..@end_date.to_date.end_of_day).ransack(params[:q])
    end
    if params[:submit_pdf_asc].present?
      if @q.result.count > 0
        @q.sorts = ['id asc', 'created_at asc'] if @q.sorts.empty?
      end
    else
      if @q.result.count > 0
        @q.sorts = ['id desc', 'created_at desc'] if @q.sorts.empty?
      end
    end
    @accounts=Account.all
    @payment_all = @q.result()

    if params[:submit_pdf].present? || params[:submit_pdf_asc].present?
      request.format = 'pdf'
      @payments = if params[:submit_pdf_asc].present?
                    @q.result(distinct: true).reorder('id asc', 'created_at asc')
                  else
                    @q.result(distinct: true).reorder('id desc', 'created_at desc')
                  end
    else
      @payments = @q.result(distinct: true).page(params[:page]).per(50)
    end
    @t_dabit=@payment_all.select('SUM(debit) as sum_debit','SUM(credit) as sum_credit','SUM(credit)-SUM(debit) as mean_sum')
    pdf_name = if params[:submit_pdf_asc].present?
                 "ASC-OP-Confirmable-Payment -#{@start_date} to #{@end_date}"
               else
                 "DESC-OP-Confirmable-Payment -#{@start_date} to #{@end_date}"
               end
    respond_to do |format|
      format.html
      format.pdf do
        # Same "Payments by Opening Balance" as payments 1-ASC/Desc OP.
        render pdf: pdf_name,
               formats: [:pdf],
               layout: 'pdf.html',
               page_size: 'A4',
               margin_top: '0',
               margin_right: '0',
               margin_bottom: '0',
               margin_left: '0',
               encoding: 'UTF-8',
               footer: { right: '[page] of [topage]' },
               show_as_html: params[:debug].present?
      end
    end
  end

  def confirmable_change
    respond_to do |format|
      if @payment.update(confirmable:1,confirmed_by: current_user.id,confirmed_at:DateTime.now)
        format.html { redirect_to confirm_index_path('q[created_at_lteq]':params[:created_at_lteq],'q[created_at_gteq]':params[:created_at_gteq]), notice: 'Payment Confirmable successfully updated.' }
        format.json { render :show, status: :ok, location: @payment }
      else
        format.html { render :edit }
        format.json { render json: @payment.errors, status: :unprocessable_entity }
      end
    end
  end

  def confirmable_change_bulk
    if params[:created_at_gteq].present?
      @start_date = params[:created_at_gteq]
      @end_date = params[:created_at_lteq]
      respond_to do |format|
        if Payment.excluding_bill_accounts.where(created_at: @start_date.to_date.beginning_of_day..@end_date.to_date.end_of_day).update_all(confirmable: 1, confirmed_by: current_user.id, confirmed_at: DateTime.now)
          format.html { redirect_to confirm_index_path('q[created_at_lteq]':params[:created_at_lteq],'q[created_at_gteq]':params[:created_at_gteq]), notice: 'Payment Confirmable successfully updated.' }
          format.json { render :show, status: :ok, location: @payment }
        else
          format.html { render :edit }
          format.json { render json: @payment.errors, status: :unprocessable_entity }
        end
      end
    end
  end

  # GET /payments/1
  # GET /payments/1.json
  def show
    @q = Payment.excluding_bill_accounts.ransack(params[:q])
    if @q.result.count > 0
      @q.sorts = ['id desc', 'created_at desc'] if @q.sorts.empty?
    end
    @accounts=Account.all
    @payments = @q.result

  end

  # GET /payments/new
  def new
    @payment = Payment.new
    apply_transaction_date_to(@payment)
    @accounts=Account.all
    @account=current_user.user_account
  end

  # GET /payments/1/edit
  def edit
    @accounts=Account.all
  end

  # POST /payments
  # POST /payments.json
  def create
    @pos_setting = PosSetting.last
    @payment = Payment.new(payment_params)
    @payment.status = ''
    create_payment_debit if payment_params[:status].present?
    handle_max_credit_debit_settings
    @accounts = Account.all
    respond_to do |format|
      if @payment.save
        AccountPaymentJob.perform_later(current_user.superAdmin.company_type, @payment.account_id)
        format.html { redirect_to payments_path, notice: 'Payment was successfully transferred.' }
        format.json { render :show, status: :created, location: @payment }
      else
        format.html { render :new }
        format.json { render json: @payment.errors, status: :unprocessable_entity }
      end
    end
  end

  # PATCH/PUT /payments/1
  # PATCH/PUT /payments/1.json
  def update
    respond_to do |format|
      if @payment.update(payment_params)
        AccountPaymentJob.perform_later(current_user.superAdmin.company_type,@payment.account_id)
        format.html { redirect_to payments_path, notice: 'Payment was successfully updated.' }
        format.json { render :show, status: :ok, location: @payment }
      else
        format.html { render :edit }
        format.json { render json: @payment.errors, status: :unprocessable_entity }
      end
    end
  end

  # DELETE /payments/1
  # DELETE /payments/1.json
  def destroy
    @payment.destroy!
    # credit = @payment.credit.to_f-@payment.debit.to_f
    # @payment.update(debit:0,amount:0,comment: "Destory Payment/Advance")
    # if @payment.account.present?
    #   @payment.account.amount = (@payment.account.amount.to_f - credit)
    #   @payment.account.save!
    # end
  AccountPaymentJob.perform_later(current_user.superAdmin.company_type,@payment.account_id)
    respond_to do |format|
      format.html { redirect_to payments_url, notice: 'Payment was successfully Deleted.' }
      format.json { render :show, status: :ok, location: @payment }
    end
  end

  def transfer
    @payment = Payment.new
    @accounts = Account.all
  end

  def view_history
    @start_date = Date.today.beginning_of_month
    @end_date =  Date.today.end_of_month
    if params[:q].present?
      @start_date = params[:q][:created_at_gteq] if params[:q][:created_at_gteq].present?
      @end_date = params[:q][:created_at_lteq] if params[:q][:created_at_lteq].present?
      @item_id = params[:q][:item_id_eq] if params[:q][:item_id_eq].present?
      params[:q][:created_at_lteq] = params[:q][:created_at_lteq].to_date.end_of_day if params[:q][:created_at_lteq].present?
    end
    @event = %w[create update destroy]
    @q = PaperTrail::Version.where(item_type:"Payment").order('created_at desc').ransack(params[:q])
    @payment_logs = @q.result.page(params[:page])
    respond_to do |format|
      format.js
    end
  end

  def account_payment
    # Extract common expressions into variables
    if current_user&.extra_settings.try(:[], 'account_ids').present?
      @accounts = Account.where(id: current_user.extra_settings['account_ids'])
    else
      @accounts = Account.all
    end
    @account_id = params.dig(:q, :account_id_eq)

    if params.dig(:q, :created_at_gteq).present?
      @start_date = params[:q][:created_at_gteq].to_date.beginning_of_day
      @end_date = params[:q][:created_at_lteq].to_date.end_of_day
      params[:q][:created_at_lteq] = params[:q][:created_at_lteq].to_date.end_of_day
      params[:q][:created_at_gteq] = params[:q][:created_at_gteq].to_date.beginning_of_day
    else
      @start_date = Time.now.beginning_of_month
      @end_date = Time.now.end_of_day
    end
    @q = Payment.excluding_bill_accounts.order(created_at: :desc).ransack(params[:q])
    @monthly_data = Payment.where(created_at: Time.now.beginning_of_month..DateTime.now.end_of_day, account_id: @account_id)
    @previous_credit = Payment.order(created_at: :desc).where(account_id: @account_id).where.not(credit: nil).first&.credit&.round(2).to_f
    @t_dabit = @q.result.select('SUM(debit) as sum_debit', 'SUM(credit) as sum_credit', '(SUM(credit) - SUM(debit)) as mean_sum')
    @account = Account.find_by(id: @account_id)
    @payments = @q.result.page(params[:page]).per(25)
    @starting_number = 1 + 25 * ([params[:page].to_i, 1].max - 1)
    return unless params[:pdf].present?

    @payments = @q.result
    print_pdf('expense-sheet', 'pdf.html', 'A4')
  end

  def payment_credit_debit_report
    @today_debit_payment = Payment.excluding_bill_accounts.where(created_at: Time.current.all_day).sum(:debit).to_f.round(2)
    @today_credit_payment = Payment.excluding_bill_accounts.where(created_at: Time.current.all_day).sum(:credit).to_f.round(2)
    @payment_debit_count = Payment.excluding_bill_accounts.where(created_at: Time.current.all_day).count(:debit)
    @payment_credit_count = Payment.excluding_bill_accounts.where(created_at: Time.current.all_day).count(:credit)
    @monthly_debit_payment = Payment.excluding_bill_accounts.where(created_at: Time.current.all_month).sum(:debit).to_f.round(2)
    @monthly_credit_payment = Payment.excluding_bill_accounts.where(created_at: Time.current.all_month).sum(:credit).to_f.round(2)
    @yearly_debit_payment = Payment.excluding_bill_accounts.where(created_at: Time.current.all_year).sum(:debit).to_f.round(2)
    @yearly_credit_payment = Payment.excluding_bill_accounts.where(created_at: Time.current.all_year).sum(:credit).to_f.round(2)
    @yearly_debit_count = Payment.excluding_bill_accounts.where(created_at: Time.current.all_year).count(:debit)
    @yearly_credit_count = Payment.excluding_bill_accounts.where(created_at: Time.current.all_year).count(:credit)
    @yearly_report = @yearly_debit_payment + @yearly_credit_payment
  end

  def csv_file_of_payments(sorting)
    headers = ['ID', 'Account', 'Debit/Benam', 'Credit/Jama', 'Balance', 'Paymentable', 'Sumarry', 'Date', 'Roznamcha Date']

    rows = @q.result.map do |payment|
      id = payment.id
      account = payment.account&.title
      debit = payment.debit.to_f.round(2)
      credit = payment.credit.to_f.round(2)
      balance = payment.amount.to_f.round(2)
      paymentable = paymentable_csv_data(payment)
      comment = payment_comment_to_csv(payment)
      created_at = payment.created_at.strftime('%d%b%y , %I:%M')
      roznamcha_date = payment.paymentable&.created_at&.strftime('%d%b%y , %I:%M')
      [id, account, debit, credit, balance, paymentable, comment, created_at, roznamcha_date]
    end

    # rows = rows.sort_by { |item| item[-1] }
    rows = rows.reverse if sorting.eql?('desc')
    csv_data = CSV.generate(headers: true) do |csv|
      csv << headers
      rows.each { |row| csv << row }
      csv << ['', 'Total:', @q.result.sum(:debit), @q.result.sum(:credit), '', '', '', '']
    end

    filename = "Payments-#{sorting}-#{Date.today}.csv"
    send_data csv_data, filename: filename, disposition: :attachment
  end

  def paymentable_csv_data(payment)
    case payment&.paymentable_type
    when 'PurchaseSaleDetail', 'Sale', 'Purchase', 'SaleReturn', 'PurchaseReturn'
      payment&.paymentable&.transaction_type
    when 'Order', 'SaleOrder', 'PurchaseOrder'
      "#{payment&.paymentable&.transaction_type} Order"
    when 'ExpenseEntry'
      if payment&.paymentable&.expense.present?
        'Expense'
      elsif payment&.paymentable&.expenseable.present?
        'P-Expense'
      end
    when 'Salary'
      if payment&.paymentable&.paid_salary.present?
        'Salary'
      elsif payment&.paymentable&.advance.present?
        'Wage Salary'
      end
    when 'Investment'
      'Investment'
    when 'LedgerBook'
      'Ledger Book'
    when 'SalaryDetail'
      'Staff Credit'
    end
  end

  def payment_comment_to_csv(payment)
    if payment.paymentable.present? && payment.paymentable.is_a?(OrderHeader)
      if payment.paymentable&.order_items_names_and_quantity != 0
        items = payment.paymentable&.order_items_names_and_quantity&.map { |name_quantity| "#{name_quantity.first} (Qty: #{name_quantity.second}, Rate: #{name_quantity.third}, Total: #{name_quantity.fourth})" }.join('; ')
      end
      "Order, #{payment.comment}, #{items}, Total: #{payment.paymentable.total_bill}"
    elsif payment.paymentable.present? && %w[PurchaseSaleDetail Sale Purchase SaleReturn PurchaseReturn].include?(payment.paymentable_type)
      if payment.paymentable&.purchase_sale_items_names_and_quantity != 0
        items = payment.paymentable&.purchase_sale_items_names_and_quantity&.map { |name_quantity| "#{name_quantity.first} (Qty: #{name_quantity.second})" }.join('; ')
      end
      "PurchaseSaleDetail, #{payment.comment}, #{items}, Total: #{payment.paymentable.total_bill}"
    elsif payment.paymentable.present? && payment.paymentable_type.eql?('ExpenseEntry')
      expense_comment = payment.paymentable.expense.present? ? payment.paymentable.expense.comment : ''
      expense_type = payment.paymentable.expense_type.present? ? payment.paymentable.expense_type.title : ''
      "ExpenseEntry, #{payment.comment}, #{expense_comment}, #{expense_type}"
    elsif payment.paymentable.present? && payment.paymentable_type.eql?('Salary')
      staff_name = payment.paymentable.staff.present? ? payment.paymentable.staff.full_name : ''
      "Salary, #{payment.comment}, #{staff_name}"
    elsif payment.paymentable.present? && payment.paymentable_type.eql?('LedgerBook')
      sys_user_name = payment.paymentable.sys_user.present? ? payment.paymentable.sys_user.name : ''
      "LedgerBook, #{payment.comment}, #{sys_user_name}"
    else
      payment.comment
    end
  end

  private

  # One saved before the user's history limit is refused (HistoryAccess).
  def set_payment
    @payment = Payment.find(params[:id])
    refuse_history_access unless history_visible?(@payment)
  end

  def payment_params
    params.require(:payment).permit(:debit, :credit, :paymentable_id, :paymentable_type, :comment,
                                    :account_id, :amount, :status, :created_at, :max_credit, :max_debit, images: [])
  end

  def create_payment_debit
    @payment_debit = Payment.new(payment_params)
    @payment_debit.account_id = @payment_debit.status
    @payment_debit.status = ''

    handle_max_debit_setting

    @payment_debit.credit = nil
    @payment_debit.comment = "#{@payment_debit.account&.title} Transfer #{@payment.credit} To #{@payment.account&.title} </> #{@payment.comment}"
    @payment.comment = "#{@payment.account&.title} Received #{@payment.credit} From #{@payment_debit.account&.title} </> #{@payment.comment}"

    @payment_debit.save!
  end

  def handle_max_debit_setting
    if @pos_setting&.extra_settings&.try(:[], 'max_credit_pay').present? || @pos_setting&.extra_settings&.try(:[], 'max_debit_pay').present?
      pos_debit_value = @pos_setting&.extra_settings&.fetch('max_debit_pay', 0).to_i
      if @payment.credit.to_f >= pos_debit_value
        @payment_debit.max_debit = @payment.credit
        @payment_debit.debit = 0
      else
        @payment_debit.debit = @payment.credit
      end
    else
      @payment_debit.debit = @payment.credit
    end
  end

  def handle_max_credit_debit_settings
    return unless @pos_setting&.extra_settings&.try(:[], 'max_credit_pay').present? || @pos_setting&.extra_settings&.try(:[], 'max_debit_pay').present?

    pos_credit_value = @pos_setting&.extra_settings&.fetch('max_credit_pay', 0).to_i
    pos_debit_value = @pos_setting&.extra_settings&.fetch('max_debit_pay', 0).to_i

    @payment.max_credit = @payment.credit if @payment.credit.to_i >= pos_credit_value
    @payment.max_debit = @payment.debit if @payment.debit.to_i >= pos_debit_value

    @payment.credit = 0 if @payment.credit.to_i >= pos_credit_value
    @payment.debit = 0 if @payment.debit.to_i >= pos_debit_value
  end
end
