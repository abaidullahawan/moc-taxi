class SalariesController < ApplicationController
  include PrefillsTransactionDate
  before_action :set_salary, only: [:show, :edit, :update, :destroy, :show_advance, :edit_advance]
  before_action :check_access

  # GET /salaries
  # GET /salaries.json
  def index
    @departments = Department.all
    if params[:q].present?
      @created_at_gteq = params[:q][:created_at_gteq] if params[:q][:created_at_gteq].present?
      @created_at_lteq = params[:q][:created_at_lteq] if params[:q][:created_at_lteq].present?
      params[:q][:created_at_lteq] = params[:q][:created_at_lteq].to_date.end_of_day if params[:q][:created_at_lteq].present?
      @paid_to = params[:q][:paid_to_eq]
      @payment_type = params[:q][:payment_type_eq]
      @id = params[:q][:staff_id_eq]
      @department=params[:q][:staff_department_id_eq]
    end
    @salary_searchs=Staff.all
    @q = Salary.ransack(params[:q])
    if @q.result.count > 0
      @q.sorts = 'id desc' if @q.sorts.empty?
    end
    
    @options_for_select = PropertyPlan.all
    @custom_pagination = params[:limit].present? ? params[:limit] : 25
    @custom_pagination = @pos_setting.custom_pagination['salaries'] if @pos_setting&.custom_pagination.present? && @pos_setting&.custom_pagination['salaries'].present?
    @salaries = @q.result.includes(:account, staff: :department).page(params[:page]).per(@custom_pagination)
    # Totals over the whole filtered set, not the page on screen: the old
    # "Total" row summed the paginated relation. A payment's amount is what it
    # booked (Salary#booked_amount).
    filtered = @q.result.unscope(:order)
    @salary_count = filtered.count
    @salary_type_totals = filtered.group(:payment_type).sum(Salary.booked_amount_sql).transform_keys(&:to_s)
    @salary_total = @salary_type_totals.values.sum.to_f
    if params[:submit_pdf].present?
      request.format = 'pdf'
    end
    @pos_setting=PosSetting.first
    respond_to do |format|
      format.html
      format.pdf do
        # Only the ticked rows when the toolbar's Export PDF sent ?ids=
        # (salaries/_export_selected); the filter form's PDF sends none.
        @salaries = ExportSelection.narrow(@q.result, params)
        render pdf: "Day-Out",
        layout: 'pdf.html',
        page_size: 'A4',
        margin_top: '0',
        margin_right: '0',
        margin_bottom: '0',
        margin_left: '0',
        footer:  {             # optional, use 'pdf_plain' for a pdf_plain.html.pdf.erb file, defaults to main layout
          right: '[page] of [topage]'},
        encoding: "UTF-8",
        show_as_html: (params[:debug].present? || false)
      end
    end

  if params[:csv].present?
    request.format = 'csv'
    csv_file_of_salaries
  end
  end

  # GET /salaries/1
  # GET /salaries/1.json
  def show
    request.format = 'pdf'
    print_pdf("Orders Detail",'pdf.html','A4')
  end

  # GET /salaries/1
  # GET /salaries/1.json
  def show_advance
  end
  def show_loan
  end

  # GET /salaries/new
  def new
    @staffs_list = activated_list("Staff")
    @salary = Salary.new(payment_type: :Salary)
    apply_transaction_date_to(@salary)
    @accounts=Account.all
    @account=current_user.user_account
  end

  def advance
    if params[:salary_sheet].present?
      session[:salary_sheet_redirect] = salary_sheet_staff_ledger_books_path
    end
    @staffs_list = activated_list("Staff")
    @salary = Salary.new(payment_type: :Advance)
    @accounts=Account.all
    @account=current_user.user_account
  end

  def loan
    @staffs_list = activated_list("Staff")
    @salary = Salary.new(payment_type: :Loan)
    @accounts=Account.all
    @account=current_user.user_account
  end

  # Pay every listed staff member in one run — the debit side of
  # salary_details#advance_all (Credit wages). Kiln tenants get the weekly
  # labour kharcha: the first three departments' crews, paid as Advance.
  # Everyone else gets "Pay salaries": active staff (non-agents on jr, as
  # Credit wages lists them), paid as Salary or Advance.
  def advance_all
    @departments = Department.all
    @kiln = %w[batha Factory].include?(@pos_setting&.sys_type)
    if params[:q].present?
    @q = Staff.ransack(params[:q])
    elsif @kiln
      @q = Staff.where(department_id: @departments.first(3)).ransack()
    else
      @q = Staff.ransack()
    end
    if @q.result.count > 0
      @q.sorts = 'name asc' if @q.sorts.empty?
    end
    @staffs_list = @q.result(distinct: true)
    unless @kiln
      @staffs = current_user.company_type.eql?('jr') ? Staff.where(is_agent: false) : Staff.all
      @staffs_list = current_user.company_type.eql?('jr') ? @staffs_list.where(is_agent: false) : @staffs_list.where(staff_type: "active")
    end
    @salary = Salary.new(payment_type: :Advance)
    @accounts=Account.all
    @account=current_user.user_account
  end
  # GET /salaries/1/edit
  def edit
    @staffs_list = activated_list("Staff")
    @accounts=Account.all
  end

  # GET /salaries/1/edit
  def edit_advance
    if params[:salary_sheet].present?
      session[:salary_sheet_redirect] = salary_sheet_staff_ledger_books_path
    end
    @staffs_list = activated_list("Staff")
    @accounts=Account.all
  end
  # POST /salaries
  def edit_loan
    @staffs_list = activated_list("Staff")
    @accounts=Account.all
  end
  # POST /salaries.json
  def create
    @salary = Salary.new(salary_params)
    @salary.balance = @salary.balance.to_f - @salary.booked_amount
    @salary.total_balance = @salary.total_balance.to_f - @salary.booked_amount
    respond_to do |format|
      # The staff member's outstanding advance is kept by the model
      # (Salary#refresh_staff_advance_amount); this action used to reset it
      # from a month total that also counted advances a salary had settled.
      if @salary.save
        PaymentBalanceJob.set(wait: 1.minutes).perform_later(current_user.superAdmin.company_type)
        if @salary.payment_type=="Advance"
          if params[:commit]=="Save with Print"
            redirect_url_sal = @salary
          else
            redirect_url_sal = salaries_path
          end
          redirect_url_sal = session[:salary_sheet_redirect] if session[:salary_sheet_redirect].present?
          format.html { redirect_to redirect_url_sal, notice: @salary.payment_type+' was successfully created.' }
          format.js   { }
        elsif @salary.payment_type=="Loan"
          # Pay Loan shares Pay Advance's form, print button included.
          format.html { redirect_to (params[:commit]=="Save with Print" ? @salary : salaries_path), notice: @salary.payment_type+' was successfully created.' }
          format.js   { }
        else
          format.html { redirect_to staffs_path, notice: @salary.payment_type+' was successfully created.' }
        end
        format.json { render :show, status: :created, location: @salary }
      else
        @staffs_list = activated_list("Staff")
        @salary = Salary.new(payment_type: :Salary)
        @accounts=Account.all
        format.html { render :new }
        format.json { render json: @salary.errors, status: :unprocessable_entity }
      end
    end
  end

  # PATCH/PUT /salaries/1
  # PATCH/PUT /salaries/1.json
  def update
    respond_to do |format|
      if @salary.update(salary_params)
        if @salary.staff_ledger_book.present?
          SalaryDetailJob.perform_later(current_user.superAdmin.company_type,@salary.staff_id)
          AccountPaymentJob.perform_later(current_user.superAdmin.company_type,@salary.account_id)
        end
        redirect_url = salaries_path
        redirect_url = session[:salary_sheet_redirect] if session[:salary_sheet_redirect].present?
        format.html { redirect_to redirect_url, notice: @salary.payment_type+' was successfully updated.' }
        format.json { render :show, status: :ok, location: @salary }
      else
        @staffs_list = activated_list("Staff")
        @salary = Salary.new(payment_type: :Salary)
        @accounts=Account.all

        format.html { render :edit }
        format.json { render json: @salary.errors, status: :unprocessable_entity }
      end
    end
  end

  def work_detail
    @departments=Department.all
    if params[:q].present?
      @created_at_gteq = params[:q][:created_at_gteq] if params[:q][:created_at_gteq].present?
      @created_at_lteq = params[:q][:created_at_lteq] if params[:q][:created_at_lteq].present?
      params[:q][:created_at_lteq] = params[:q][:created_at_lteq].to_date.end_of_day if params[:q][:created_at_lteq].present?
      @paid_to = params[:q][:paid_to_eq]
      @payment_type = params[:q][:payment_type_eq]
      @q = Salary.ransack(params[:q])
      @p = SalaryDetail.ransack(params[:q])
      @staff=params[:q][:staff_id_eq]
      @staff_detail=Staff.find(params[:q][:staff_id_eq])
    else
      @q = Salary.where(staff_id: Staff.first.id).ransack(params[:q])
      @p = SalaryDetail.where(staff_id: Staff.first.id).ransack(params[:q])
      @staff=Staff.first.id
      @staff_detail=Staff.where(department_id: @departments.first.id).first
    end
    puts "*******************************************"
    puts @staff
    puts "*******************************************"
    if @q.result.count > 0
      @q.sorts = 'id desc' if @q.sorts.empty?
    end
    @salary_searchs=Staff.all
    @salaries = @q.result(distinct: true)
    if @p.result.count > 0
      @p.sorts = 'id desc' if @p.sorts.empty?
    end
    @salary_details = @p.result(distinct: true)
    if params[:submit_pdf].present?
      request.format = 'pdf'
    end
    @pos_setting=PosSetting.first
    respond_to do |format|
      format.html
      format.pdf do
        render pdf: "Day-Out",
        layout: 'pdf.html',
        page_size: 'A4',
        margin_top: '0',
        margin_right: '0',
        margin_bottom: '0',
        margin_left: '0',
        footer:  {             # optional, use 'pdf_plain' for a pdf_plain.html.pdf.erb file, defaults to main layout
          right: '[page] of [topage]'},
        encoding: "UTF-8"
      end
    end
  end
  # DELETE /salaries/1
  # DELETE /salaries/1.json
  def destroy
    # @salary.payment.destroy_all
    @salary.destroy
    SalaryDetailJob.perform_later(current_user.superAdmin.company_type,@salary.staff_id)
    AccountPaymentJob.perform_later(current_user.superAdmin.company_type,@salary.account_id)
    # The row menu deletes remotely; shared/_crm_row_action (via destroy.js.erb)
    # reads these to remove row_<id> and raise the toast. Without format.js the
    # request fell through to UnknownFormat and the row stayed on screen.
    @model_object = @salary
    flash.now[:notice] = "#{@salary.payment_type} ##{@salary.id} deleted."
    respond_to do |format|
      format.html { redirect_to salaries_url, notice: 'Record was successfully Destroyed.' }
      format.json { render_to :show, status: :ok, location: @salary }
      format.js   { render :destroy, layout: false }
    end
  end
  def view_history
    @start_date = Date.today.beginning_of_month
    @end_date = Date.today.end_of_month
    if params[:q].present?
      @start_date = params[:q][:created_at_gteq] if params[:q][:created_at_gteq].present?
      @end_date = params[:q][:created_at_lteq] if params[:q][:created_at_lteq].present?
      @item_id = params[:q][:item_id_eq] if params[:q][:item_id_eq].present?
      if params[:q][:created_at_lteq].present?
        params[:q][:created_at_lteq] =
          params[:q][:created_at_lteq].to_date.end_of_day
      end
    end
    @event = %w[create update destroy]
    @q = PaperTrail::Version.where(item_type: 'Salary').order('created_at desc').ransack(params[:q])
    @salary_logs = @q.result.page(params[:page])
    respond_to do |format|
      format.js
    end
  end

  def analytics
    type = params[:type]
    case type
    when 'weekly'
      date_limit = DateTime.current.all_week
    when 'monthly'
      date_limit = DateTime.current.all_month
    when 'yearly'
      date_limit = DateTime.current.all_year
    else
      date_limit = DateTime.current.all_day
    end

    if params[:q].present?
      params[:q][:created_at_gteq] = params[:q][:created_at_gteq].to_date.beginning_of_day if params[:q][:created_at_gteq].present?
      params[:q][:created_at_lteq] = params[:q][:created_at_lteq].to_date.end_of_day if params[:q][:created_at_lteq].present?
      @q = Salary.joins(staff: :department).includes(staff: :department).ransack(params[:q])
    else
      @q = Salary.joins(staff: :department).includes(staff: :department).where(created_at: date_limit).ransack(params[:q])
    end
    @salaries_paid_staff = @q.result.group('staffs.name').sum(:total_balance)
    @advance_paid_staff = @q.result.group('staffs.name').sum(Salary.advance_paid_sql)
    @salaries_paid_department = @q.result.group('departments.title').sum(:total_balance)
    @advance_paid_department = @q.result.group('departments.title').sum(Salary.advance_paid_sql)
    @salaries_date_paid = @q.result.group("date(salaries.created_at)").sum(:total_balance)
    @advance_date_paid = @q.result.group("date(salaries.created_at)").sum(Salary.advance_paid_sql)
    respond_to do |format|
      format.js
    end
  end

  private
    # Use callbacks to share common setup or constraints between actions.
    def set_salary
      @salary = Salary.find(params[:id])
    end

    # Never trust parameters from the scary internet, only allow the white list through.
    def salary_params
      params.require(:salary).permit(:payment_type, :paid_to, :paid_salary, :advance, :leaves_in_month, :staff_id, :created_at, :updated_at, :account_id, :balance, :total_balance,:comment)
    end

    def activated_list(model_name)
      model_name.constantize.where(terminated: false, deleted: false)
    end


    def csv_file_of_salaries
      headers = ['ID', 'Name', 'Paid', 'Balance', 'OutSt Balance', 'Leave', 'Paid By', 'Date/Time', 'Comment']
      # Only the ticked rows when the toolbar's Export CSV sent ?ids=
      # (salaries/_export_selected); the filter form's CSV sends none.
      records = ExportSelection.narrow(@q.result, params)

      rows = records.map do |salary|
        id = salary.id
        name = salary&.staff&.full_name 
        # A Salary's amount is paid_salary; this column printed `advance`,
        # which on a Salary is the advance it deducted.
        paid = salary.booked_amount.round(2)
        # staff and account are nil once soft-deleted (acts_as_paranoid)
        balance = salary.staff&.wage_debit.to_f.round(2)
        outst_balance = salary.total_balance.to_f.round(2)
        leave = salary.leaves_in_month
        paid_by = salary.account&.title
        date_time = salary.created_at.strftime("%A,  %d-%b-%y at %H:%M%p") 
        comment = salary.comment
        [id, name, paid, balance, outst_balance, leave, paid_by, date_time , comment]
      end
  
      csv_data = CSV.generate(headers: true) do |csv|
        csv << headers
        rows.each { |row| csv << row }
        csv << ['', 'Total:', records.unscope(:order).sum(Salary.booked_amount_sql), '', '', '', '']
      end
  
      filename = "salaries--#{Date.today}.csv"
      send_data csv_data, filename: filename, disposition: :attachment
    end

end

# staff_ledger_books = StaffLedgerBook.joins(:staff).where(staff_id: @salary.staff_id).where('credit>0 or debit>0').order('staffs.name asc', 'staff_ledger_books.created_at desc')
# debit_credit_balance = staff_ledger_books.select('SUM(debit) as sum_debit','SUM(credit) as sum_credit','SUM(credit)-SUM(debit) as mean_sum').first
# balance = debit_credit_balance.mean_sum
# staff_ledger_books = staff_ledger_books.first(500)
# staff_ledger_books.each do |lb|
#   if lb.balance!=balance
#     lb.balance=balance
#     lb.save!
#   end
#   balance=balance.to_f+(lb.debit.to_f-lb.credit.to_f)
# end
