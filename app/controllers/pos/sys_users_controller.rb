class Pos::SysUsersController < ApplicationController
  include SysUsersCsvMethods
  include PdfCsvGeneralMethod
  include SysUsersHelper

  before_action :check_access, only: %i[index show edit update destroy]
  before_action :set_sys_user, only: %i[show edit update destroy ledger_balance_adjust]
  before_action :set_edit_new_data, only: %i[new edit]

  # GET /sys_users
  # GET /sys_users.json
  def index
    @q = SysUser.order('name asc').where(for_crms: [false, nil]).ransack(params[:q])
    @sys_users = @q.result.page(params[:page])
    @sys_user_balance = @q.result.sum(:balance).to_f.round(2)
    @all_user = SysUser.where(for_crms: [false, nil]).all
    @user_types = UserType.all

    download_sys_users_csv_file if params[:csv].present?
    download_sys_users_pdf_file if params[:pdf].present?
    send_email_file if params[:email].present?
    export_file if params[:export_data].present?
    @count_sys_user = SysUser.all.group(:user_group).count
    @count_status = SysUser.all.group(:status).count

    @user_count = []
    @user_count.push(SysUser.where('balance > 0').count)
    @user_count.push(SysUser.where('balance < 0').count)
    @user_count.push(SysUser.where('balance = 0').count)

    @user_group_title = @count_sys_user.keys
    @user_group_count = @count_sys_user.values
    @status_title = @count_status.keys
    @status_count = @count_status.values

    @total_cities_count = Contact.joins(:city).group('cities.title').count
    @city_title = @total_cities_count.keys.map { |a| a.gsub(' ', '-') }
    @city_user = @total_cities_count.values

    @balance_sum = []
    @balance_sum.push(SysUser.where('balance > 0').sum(:balance).to_f)
    @balance_sum.push(SysUser.where('balance < 0').sum(:balance).to_f)
  end

  # GET /sys_users/1
  # GET /sys_users/1.json
  def show
    @user_types = UserType.all
    @cities = City.all
    @countries = Country.all

    respond_to do |format|
      format.js
      format.html

    end
  end

  # The party's balance and the running balance on each of their ledger
  # entries, by the one rule every save uses: opening balance plus credit less
  # debit (LedgerBook.recalculate_running_balances_for_sys_user!). This used to
  # write credit less debit alone, so refreshing a party with an opening
  # balance lost it until their next entry put it back.
  def update_balance
    sys_user = SysUser.find(params[:id])
    LedgerBook.recalculate_running_balances_for_sys_user!(sys_user.id)
    @updated_balance = sys_user.reload.balance.to_f
    render json: { updated_balance: @updated_balance }
  end

  def payable
    # Not in the :check_access before_action — set the same permission the
    # shared toolbar / row menu gates read, or check_can_* raises on nil.
    @module_permission = module_permission_for('sys_users')

    @q = SysUser.where('balance > 0').ransack(params[:q])
    @q.sorts = 'name asc' if @q.result.exists? && @q.sorts.empty?
    @name = params.dig(:q, :name_or_code_cont)
    filtered = @q.result(distinct: true)

    # PDF / CSV / export need the full filtered set, not a page of it. The HTML
    # listing is paginated the same way #customer / #supplier are — unpaginated
    # this used to dump every payable party into one response.
    if params[:submit_pdf_staff_with].present?
      @q.sorts = 'name desc' if @q.result.exists? && @q.sorts.empty?
      @sys_users = @q.result(distinct: true)
      print_pdf('index_staff_wise', 'pdf.html', 'A4')
    elsif params[:submit_csv_staff_with].present?
      @sys_users = filtered
      createCSV
    elsif params[:export_data].present?
      @sys_users = filtered
      export_file
    else
      @sys_users = filtered.includes(:user_type).page(params[:page])
      assign_ledger_summary(filtered)
      assign_last_ledger_at(@sys_users)
    end
  end

  def receiveable
    @module_permission = module_permission_for('sys_users')

    @q = SysUser.where('balance < 0').ransack(params[:q])
    @q.sorts = 'name asc' if @q.result.exists? && @q.sorts.empty?
    @name = params.dig(:q, :name_or_code_cont)
    filtered = @q.result(distinct: true)

    # PDF / CSV walk @sys_users in full. Paginate only the HTML listing so an
    # export is not limited to the current page.
    if params[:submit_pdf_staff_with].present?
      @sys_users = filtered
      print_pdf('index_staff_wise', 'pdf.html', 'A4')
    elsif params[:submit_csv_sys_user_receivable].present?
      @sys_users = filtered
      createCSV
    elsif params[:export_data].present?
      @sys_users = filtered
      export_file
    else
      @sys_users = filtered.includes(:user_type).page(params[:page])
      assign_ledger_summary(filtered)
      assign_last_ledger_at(@sys_users)
    end
  end

  def customer
    check_access_of('sys_users/customer')
    @sys_user_all = SysUser.where(user_group: ['Customer'])
    @q = SysUser.where(user_group: ['Customer']).ransack(params[:q])
    @q.sorts = 'id asc' if @q.result.count > 0 && @q.sorts.empty?
    @name = params[:q][:name_or_code_cont] if params[:q].present?
    # Paginated, like #index above. Unpaginated this rendered every customer in
    # one response: 13,257 rows on this tenant, a 31.5MB document that took 33
    # seconds to build and left the loading overlay up the whole time, which
    # read as a hung page rather than a slow one.
    @sys_users = @q.result.page(params[:page])
    @user_types = UserType.all
    assign_directory_summary(@q.result)
    if params[:submit_pdf_staff_with].present?
      @q.sorts = 'created_at desc' if @q.result.count > 0 && @q.sorts.empty?
      @sys_users_pdf = @q.result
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
                 footer: {             # optional, use 'pdf_plain' for a pdf_plain.html.pdf.erb file, defaults to main layout
                   right: '[page] of [topage]'
                 },
                 encoding: 'UTF-8',
                 show_as_html: (params[:debug].present? || false)
        end
      end
    end
  end

  def supplier
    check_access_of('sys_users/supplier')
    @sys_user_all = SysUser.where(user_group: ['Supplier'])
    @q = SysUser.where(user_group: ['Supplier']).ransack(params[:q])
    @q.sorts = 'id asc' if @q.result.count > 0 && @q.sorts.empty?
    @name = params[:q][:name_or_code_cont] if params[:q].present?
    # Paginated for the same reason as #customer above — this tenant has few
    # suppliers, but the action has no upper bound on another one.
    @sys_users = @q.result.page(params[:page])
    @user_types = UserType.all
    assign_directory_summary(@q.result)
    if params[:submit_pdf_staff_with].present?
      @q.sorts = 'created_at desc' if @q.result.count > 0 && @q.sorts.empty?
      @sys_users_pdf = @q.result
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
                 footer: {             # optional, use 'pdf_plain' for a pdf_plain.html.pdf.erb file, defaults to main layout
                   right: '[page] of [topage]'
                 },
                 show_as_html: (params[:debug].present? || false)
        end
      end
    end
  end

  def own
    check_access_of('sys_users/own')
    @sys_user_all = SysUser.where(user_group: ['Own'])
    @q = SysUser.where(user_group: ['Own']).ransack(params[:q])
    @q.sorts = 'id asc' if @q.result.count > 0 && @q.sorts.empty?
    @name = params[:q][:name_or_code_cont] if params[:q].present?
    @sys_users = @q.result
    @user_types = UserType.all
    if params[:submit_pdf_staff_with].present?
      @q.sorts = 'created_at desc' if @q.result.count > 0 && @q.sorts.empty?
      @sys_users_pdf = @q.result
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
                 footer: {             # optional, use 'pdf_plain' for a pdf_plain.html.pdf.erb file, defaults to main layout
                   right: '[page] of [topage]'
                 },
                 encoding: 'UTF-8',
                 show_as_html: (params[:debug].present? || false)
        end
      end
    end
  end

  # GET /sys_users/new
  def new
    @sys_user = SysUser.new
    @sys_user.notes.build
    @sys_user.build_contact
    @sys_user.follow_ups.build
    @sys_user.chart_of_account_links.build
  end

  # GET /sys_users/1/edit
  def edit; end

  # POST /sys_users
  # POST /sys_users.json
  def create
    @sys_user = SysUser.new(sys_user_params)
    @sys_user.chart_of_account_links.clear unless params.dig(:sys_user, :chart_of_account_links_attributes, '0', :chart_of_account_id).present?
    respond_to do |format|
      if @sys_user.save
        format.html { redirect_to get_request_referrer, notice: 'Sys user was successfully created.' }
        format.json { render :show, status: :created, location: @sys_user }
      else
        format.html { redirect_to new_pos_sys_user_path, alert: @sys_user.errors.full_messages[0] }
        format.json { render json: @sys_user.errors, status: :unprocessable_entity }
      end
    end
  end

  # PATCH/PUT /sys_users/1
  # PATCH/PUT /sys_users/1.json
  def update
    if params[:order_id] && params[:commit]
      remark = OrderHeader.find_order(params[:order_id], params[:order_type]).remarks.new(body: sys_user_params[:name],
                                                message: "#{current_user.name}  -  #{current_user.user_name}",
                                                from_cnic: @sys_user.cnic,
                                                from_phone: @sys_user.contact&.mobile,
                                                comment: @sys_user.name, remark_type: 'Transfer')
      remark.profile_image.attach(@sys_user.profile_image&.blob)
      remark.save!
    end
    respond_to do |format|
      if @sys_user.update!(sys_user_params)
        format.html { redirect_to get_request_referrer, notice: 'Sys user was successfully updated.' }
        format.json { render :show, status: :ok, location: @sys_user }
      else
        format.html { render :edit }
        format.json { render json: @sys_user.errors, status: :unprocessable_entity }
      end
    end
  end

  # DELETE /sys_users/1
  # DELETE /sys_users/1.json
  def destroy
    @sys_user.destroy!
    respond_to do |format|
      format.html { redirect_to pos_sys_users_path, notice: 'Sys User was successfully Deleted.' }
      format.json { render :show, status: :ok, location: @sys_user }
    end
    rescue ActiveRecord::InvalidForeignKey
    respond_to do |format|
      format.html { redirect_to pos_sys_users_path, alert: "Sys User Can't be Deleted" }
      format.json { render :show, status: :ok, location: @sys_user }
    end
  end

  # GET /sys_users/1
  # GET /sys_users/1.json
  def sys_user_balance
    sys_user = SysUser.find(params[:sys_user_id])
    respond_to do |format|
      format.json { render json: { status: 'success', balance: sys_user.balance }, status: :ok }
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
    @q = PaperTrail::Version.where(item_type: 'SysUser').order('created_at desc').ransack(params[:q])
    @sys_user_logs = @q.result.page(params[:page])
    respond_to do |format|
      format.js
    end
  end

  def ledger_balance_adjust
    # In the request, on the tenant it is already connected to. The job it ran
    # (perform_now) re-connected the whole process by the user's own
    # company_type, which staff do not have.
    LedgerBook.recalculate_running_balances_for_sys_user!(@sys_user.id)
    flash[:notice] = 'Balance fixed'
    redirect_to request.referrer
  end

  private

  # Headline figures for the customer / supplier directory tiles.
  #
  # Computed over the FILTERED relation, not the paginated page: the old
  # template's only aggregate was a totals row that summed whatever page you
  # were on while calling itself "total", so page 2 of a search reported a
  # different total from page 1.
  #
  # Three grouped counts rather than loading the rows — this relation is 13,257
  # records on the live tenant.
  #
  # `occupation` is counted as a contact number because that is what the column
  # actually holds: 10,874 of those 13,257 values match a phone shape. The
  # REGEXP is MySQL-specific, which is safe here (the app is mysql2-only) but is
  # the reason this is a raw count rather than a scope on the model.
  def assign_directory_summary(relation)
    base = relation.except(:order, :limit, :offset)

    @directory_total  = base.count
    @directory_active = base.where(status: SysUser.statuses['Active']).count
    @directory_with_contact =
      base.where("occupation REGEXP ?", '^[+0-9][0-9 ()-]{6,}$').count
  rescue StandardError => e
    # A summary that cannot be computed must not take the listing down with it.
    Rails.logger.warn("[sys_users] directory summary failed: #{e.class}: #{e.message}")
    @directory_total  ||= relation.count
    @directory_active ||= 0
    @directory_with_contact ||= 0
  end

  # Headline figures for receivable / payable tiles — over the FILTERED set,
  # not the paginated page. The old templates only summed the rendered rows
  # under a bare "total", so page 2 reported a different figure from page 1.
  def assign_ledger_summary(relation)
    base = relation.except(:order, :limit, :offset)

    @ledger_total_count   = base.count
    @ledger_total_balance = base.sum(:balance).to_f.abs
    @ledger_active        = base.where(status: SysUser.statuses['Active']).count
  rescue StandardError => e
    Rails.logger.warn("[sys_users] ledger summary failed: #{e.class}: #{e.message}")
    @ledger_total_count   ||= relation.count
    @ledger_total_balance ||= 0
    @ledger_active        ||= 0
  end

  # One GROUP BY for the last ledger timestamp on this page, instead of
  # sys_user.ledger_books.last per row (N queries, and loading every book).
  def assign_last_ledger_at(users)
    ids = Array(users).map(&:id)
    @last_ledger_at = if ids.empty?
                        {}
                      else
                        LedgerBook.where(sys_user_id: ids).group(:sys_user_id).maximum(:created_at)
                      end
  rescue StandardError => e
    Rails.logger.warn("[sys_users] last ledger lookup failed: #{e.class}: #{e.message}")
    @last_ledger_at = {}
  end

  # Use callbacks to share common setup or constraints between actions.
  def set_sys_user
    @sys_user = SysUser.find(params[:id])
  end

  # Never trust parameters from the scary internet, only allow the white list through.
  def sys_user_params
    params.require(:sys_user).permit(
      :code,
      :cnic,
      :name,
      :user_type_id,
      :user_group,
      :status,
      :occupation,
      :credit_status,
      :credit_limit,
      :opening_balance,
      :profile_image,
      :balance,
      :gst,
      :ntn,
      :father,
      :nom_name,
      :nom_father,
      :nom_cnic,
      :nom_relation,
      :for_crms,
      :suffix,
      contact_attributes: %i[
        id
        address
        home
        office
        mobile
        fax
        email
        comment
        status
        city_id
        country_id
        sys_user_id
        permanent_address
        contactable_type
        contactable_id
        date_of_birth
      ],
      notes_attributes: %i[
        id
        message
        assigned_to_id
        created_by
        notable_id
        notable_type
      ],
      follow_ups_attributes: %i[
        id
        reminder_type
        task_type
        priority
        assigned_to_id
        created_by
        date
        comment
        followable_id
        followable_type
      ],
      chart_of_account_links_attributes: %i[
        id
        chartable_id
        chartable_type
        chart_of_account_id
      ],
      cms_data: {}
    )
  end

  def createCSV
    if params[:submit_csv_staff_with].present?
      csv_data = payable_csv
    elsif params[:submit_csv_sys_user_receivable].present?
      puts '-------------------------'
      csv_data = receiveable_csv
    end
    request.format = 'csv'
    respond_to do |format|
      format.html
      format.csv { send_data csv_data, filename: "index_staff_wise - #{Date.today}.csv" }
    end
  end

  def download_sys_users_csv_file
    @sys_users = @q.result
      header_for_csv = %w[id code name user_group status occupation opening_balance balance jama_benam address mobile]
      data_for_csv = get_data_for_sys_users_csv
    generate_csv(data_for_csv, header_for_csv,
                 "Sys-users-Total-#{@sys_users.count}-#{DateTime.now.strftime('%d-%m-%Y-%H-%M')}")
  end

  def download_sys_users_pdf_file
    sort_data_according
    generate_pdf(@sorted_data.as_json, "Sys-users-Total-#{@sorted_data.count}-#{DateTime.now.strftime('%d-%m-%Y-%H-%M')}",
                 'pdf.html', 'A4', false, 'pos/sys_users/index.pdf.erb')
  end

  def send_email_file
    sort_data_according
    EmailJob.perform_later(@sorted_data.as_json, 'sys_users/index.pdf.erb', params[:email_value],
                           params[:email_choice], params[:subject], params[:body],
                           current_user, "Sys-users-Total-#{@sorted_data.count}-#{DateTime.now.strftime('%d-%m-%Y-%H-%M')}")
    flash[:notice] = if params[:email_value].present?
                       "Email has been sent to #{params[:email_value]}"
                     else
                       "Email has been sent to #{current_user.email}"
                     end
    redirect_to pos_sys_users_path
  end

  def sort_data_according
    @sorted_data = []
    data = params[:pdf] == 'without_jama_benam_pdf' ? @q.result.where.not(balance: 0) : @q.result
    data.each do |d|
      @sorted_data << {
        id: d.id,
        code: d.code,
        name: d.name,
        user_group: d.user_group,
        status: d.status,
        occupation: d.occupation,
        opening_balance: d.opening_balance.to_f.round(2),
        balance: d.balance.to_f.round(2),
        jama_benam: if d.balance.to_f.zero?
                      'Nill'
                    else
                      d.balance.to_f.positive? ? 'Jama' : 'Benam'
                    end,
        address: d.contact&.city&.title,
        mobile: d.contact&.mobile
      }
    end
  end

  def export_file
    export_data('SysUser')
  end

  def set_edit_new_data
    @user_types = UserType.all
    @cities = City.all
    @countries = Country.all
    @staff = Staff.all
    @chart_of_accounts = ChartOfAccount.all
  end

  # The tabbed listings (customer / supplier / own) are not in the :check_access
  # before_action above, so nothing else sets @module_permission for them — and
  # the shared toolbar/row partials read it for every can_* gate. Set it here as
  # well as guarding, or the views raise NoMethodError on nil.
  def check_access_of(tempModule)
    permission = @all_permissions&.find_by(module: tempModule.to_s)
    @module_permission = permission
    return if permission.blank?

    if check_is_hidden(permission)
      respond_to do |format|
        format.html { redirect_to dashboard_path, alert: 'Your system does not have this module' }
      end
    elsif check_can_accessed(permission)
      respond_to do |format|
        format.html { redirect_to dashboard_path, alert: 'you are not authorized.' }
      end
    end
  end
end
