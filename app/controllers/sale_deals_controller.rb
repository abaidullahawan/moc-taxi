# Re-sale and fresh-sale deals (housing). A deal is a split Sale of kind
# ReSaleDeal or NewSaleDeal; it was a purchase_sale_details row of
# transaction_type 8 / 9 before the voucher split, and the screens still speak
# those numbers (Sale::LEGACY_DEAL_TYPES) and post under params[:purchase_sale_detail].
class SaleDealsController < ApplicationController
  DEAL_KINDS = %w[ReSaleDeal NewSaleDeal].freeze

  # The lists read only the user's sales history (HistoryAccess).
  reads_within_history only: %i[index requested]
  before_action :check_access, except: [:show]
  include PdfCsvGeneralMethod
  include SaleDealsHelper

  # destroy finds its own record: see #destroy for why it must not 404.
  before_action :set_sale_deal, only: %i[show edit update approve_requested_deal]
  before_action :set_data, only: %i[new edit create update index requested]
  skip_before_action :authenticate_user!, only: [:show]
  before_action :set_stamps

  # GET /sale_deals
  # GET /sale_deals.json
  def index
    @q = Sale.includes(:sys_user, :sale_items).order('id desc')
    if params.dig(:q, :created_at_gteq).present? || params.dig(:q, :created_at_lteq).present?
      params[:q][:created_at_gteq] = params[:q][:created_at_gteq]&.to_date&.beginning_of_day
      params[:q][:created_at_lteq] = params[:q][:created_at_lteq]&.to_date&.end_of_day
      @date_gteq = params[:q][:created_at_gteq]&.to_date&.beginning_of_day
      @date_lteq = params[:q][:created_at_lteq]&.to_date&.end_of_day
      @q = @q.where(kind: DEAL_KINDS).ransack(params[:q])
    else
      @date_gteq = DateTime.now.to_date&.beginning_of_month
      @date_lteq = DateTime.now.to_date&.end_of_month
      @q = @q.where(kind: DEAL_KINDS, created_at: @date_gteq..@date_lteq).ransack(params[:q])
    end
    download_sale_deals_pdf_file if params[:pdf].present?
    download_sale_deals_csv_file if params[:csv].present?
    @sale_deals = @q.result.page(params[:page]).per(25)
    @starting_number = 1 + 25 * ([params[:page].to_i, 1].max - 1)
    @requested_count = Sale.where(kind: DEAL_KINDS, status: 'UnClear').count

    @seller_stamps_count = @q.result.where(payment_method: 0).count
    @buyer_stamps_count = @q.result.where(payment_method: 1).count
    @no_stamps_count = @q.result.where(payment_method: 2).count
    @both_count = @q.result.where(payment_method: 3).count
  end

  # GET /sale_deals/1
  # GET /sale_deals/1.json
  def show
    return show_sale_pdf if params[:pdf].present?
  end

  # GET /sale_deals/new
  def new
    @sale_deal = Sale.new
    @sale_deal.sale_items.build
    @sale_deal.follow_ups.build
  end

  # GET /sale_deals/1/edit
  def edit; end

  # POST /sale_deals
  # POST /sale_deals.json
  def create
    @sale_deal = Sale.new(sale_deal_params)
    # A deal raised by a super admin or a developer is approved on the spot;
    # everyone else's is created UnClear and goes to Requested for approval.
    #
    # Decided here, not in the form. :status is permitted by sale_deal_params,
    # so the hidden field the form posts is client-supplied — anyone could send
    # status=Clear and self-approve. The form still posts UnClear as the
    # default for the ordinary case; this line is what actually grants the
    # exemption, and it cannot be forged.
    @sale_deal.status = auto_approve_deals? ? 'Clear' : 'UnClear'
    create_sys_user

    respond_to do |format|
      if @sale_deal.save
        # modify_salary_details if @sale_deal.staff_id.present?
        # @ledger_book = LedgerBook.new(sys_user_id: @sale_deal&.sys_user.id, debit: @sale_deal&.total_bill.to_f, credit: @sale_deal&.amount.to_f,
        #                               balance: (@sale_deal&.sys_user&.balance.to_f - @sale_deal&.remaining_balance.to_f),
        #                               comment: 'Voucher #' + @sale_deal&.id.to_s,
        #                               purchase_sale_detail_id: @sale_deal.id, account_id: @sale_deal&.account_id)
        # @ledger_book.save!
        type = params[:purchase_sale_detail]['transaction_type'] == 'ReSaleDeal' ? 8 : 9
        qr_link_generator

        format.js
        # The old message told everyone to seek approval. An auto-approved
        # deal needs none, so saying so would send the user looking for a
        # queue their deal is not in.
        notice = if auto_approve_deals?
                   'Sale Deal was created and approved.'
                 else
                   'Please Take Approval from admin.'
                 end
        format.html { redirect_to sale_deals_path('q[transaction_type_eq]': type), notice: notice }
        format.json { render :show, status: :created, location: @sale_deal }
      else
        format.html { render :new }
        format.json { render json: @sale_deal.errors, status: :unprocessable_entity }
      end
    end
  end

  # PATCH/PUT /sale_deals/1
  # PATCH/PUT /sale_deals/1.json
  def update
    return approve_requested_deal if params[:approve].present?

    respond_to do |format|
      @before_update_carriage_loading = @sale_deal.carriage + @sale_deal.loading
      if @sale_deal.update(sale_deal_params)
        update_sys_user
        type = params[:purchase_sale_detail]['transaction_type'] == 'ReSaleDeal' ? 8 : 9
        # modify_update_salary_details if @sale_deal.staff_id.present?
        format.html { redirect_to sale_deals_path('q[transaction_type_eq]': type), notice: 'Sale Deal was successfully updated.' }
        format.json { render :show, status: :ok, location: @sale_deal }
      else
        format.html { render :edit }
        format.json { render json: @sale_deal.errors, status: :unprocessable_entity }
      end
    end
  end

  # DELETE /sale_deals/1
  # DELETE /sale_deals/1.json
  # Idempotent: a Delete for a deal that is already gone answers like a
  # successful one instead of raising RecordNotFound. A double click, or a
  # second Delete on a row still on screen, used to 404 — and crm_scaffold's
  # fallback for a failed row action re-sends it as a plain HTML request, which
  # turned the 404 into a full error page for a deal that had been deleted.
  #
  # @model_object is what shared/_crm_row_action (destroy.js) reads to find
  # row_<id>, so the row leaves the list either way.
  def destroy
    @sale_deal = check_history!(Sale.where(kind: DEAL_KINDS).find_by(id: params[:id]))
    @model_object = @sale_deal || Sale.new(id: params[:id])

    if @sale_deal.nil?
      flash.now[:notice] = 'This deal was already deleted.'
    elsif @sale_deal.destroy
      flash.now[:notice] = 'Sale Deal was successfully deleted.'
    else
      flash.now[:alert] = @sale_deal.errors.full_messages.to_sentence.presence ||
                          'This deal could not be deleted.'
      # It is still there, so its row must stay: the partial removes any row
      # it is given an id for.
      @model_object = nil
    end

    respond_to do |format|
      format.html { redirect_to sale_deals_url, flash.now[:alert] ? { alert: flash.now[:alert] } : { notice: flash.now[:notice] } }
      format.json { head(flash.now[:alert] ? :unprocessable_entity : :no_content) }
      format.js   { render layout: false }
    end
  end

  def requested
    @requested = Sale.includes(:sys_user, :sale_items).where(kind: DEAL_KINDS, status: 'UnClear')
  end

  def check_ms_no
    ms_no = params[:ms_no]
    id = params[:id].present? ? params[:id] : nil

    if ms_no.present? && Sale.where(kind: DEAL_KINDS).where.not(id: id).exists?(job_no: ms_no)
      render json: { status: 'exists' }
    else
      render json: { status: 'not_exists' }
    end
  end

  def check_form_no
    form_no = params[:form_no]
    id = params[:id].present? ? params[:id] : nil

    if form_no.present? && Sale.where(kind: DEAL_KINDS).where.not(id: id).exists?(dispatched_to: form_no)
      render json: { status: 'exists' }
    else
      render json: { status: 'not_exists' }
    end
  end

  private

  # Use callbacks to share common setup or constraints between actions.
  def set_sale_deal
    @sale_deal = check_history!(Sale.includes(:sys_user, :sale_items).where(kind: DEAL_KINDS).find(params[:id]))
  end

  def create_sys_user
    code = 'AGC-' + '%.4i' % (SysUser.maximum(:id).present? ? SysUser.maximum(:id).next : 1)
    user_id = SysUser.create(code: code, name: params[:purchase_sale_detail][:sys_users][:name], occupation: params[:purchase_sale_detail][:sys_users][:occupation], user_type_id: UserType.first.id)
    @sale_deal[:sys_user_id] = user_id.id
  end

  def update_sys_user
    @sale_deal.sys_user.update(name: params[:purchase_sale_detail][:sys_users][:name], occupation: params[:purchase_sale_detail][:sys_users][:occupation])
  end

  def set_data
    @project_name = get_setting('project_name')
    @payment_status = get_setting('payment_status')
    @transaction_type = get_setting('transaction_type')
    @deal = get_setting('deal')
    @source = get_setting('source')
    @category = get_setting('category')
    @staffs = Staff.where(staff_type: 'active')
    @sys_users = SysUser.all.where(for_crms: [false, nil])
    @accounts = Account.all
    @products = Product.all
    created_by_ids = current_user.created_by_ids_list_to_view
    @all_agents = User.where('company_type=? or created_by_id=?', current_user.company_type, created_by_ids).pluck(:name,
      :id)
    roles_mask = current_user&.allowed_to_view_roles_mask_for
    @users = User.where(roles_mask: roles_mask).where('company_type=? or created_by_id=?', current_user&.company_type,
                                                      created_by_ids)
    @deal_count = Sale.joins(:sale_items).where(kind: DEAL_KINDS).group('sale_items.size_4').count
    @payment_status_count = Sale.joins(:sale_items).where(kind: DEAL_KINDS).group('sale_items.size_7').count
  end

  def qr_link_generator
    website = PosSetting.first.website.to_s
    company_mask = PosSetting.first.company_mask.to_s
    sale_deal_id = @sale_deal.id.to_s

    qrcode = "#{website}/sale_deals/#{sale_deal_id}?receivable=#{company_mask}&pdf=true"

    if @sale_deal.links.blank?
      @sale_deal.links.create(qrcode: qrcode)
    else
      @sale_deal.links.first.update(qrcode: qrcode)
    end
  end

  # Never trust parameters from the scary internet, only allow the white list through.
  # The form posts the legacy transaction_type name, which is the deal's kind.
  def sale_deal_params
    permitted = params.require(:purchase_sale_detail).permit(:sys_user_id, :transaction_type, :total_bill, :amount, :discount_price,
                                                 :status, :comment, :voucher_id, :created_at, :account_id, :carriage,
                                                 :loading, :order_id, :created_at, :staff_id, :bill_no, :user_name,
                                                 :destination, :l_c, :g_d, :g_d_type, :g_d_date, :quantity,
                                                 :dispatched_to, :despatch_date, :job_no, :reference_no, :company_name,
                                                 :with_gst, :remaining_balance, :payment_detail, :payment_method,
                                                 purchase_sale_images: [])
    kind = permitted.delete(:transaction_type)
    permitted[:kind] = kind if DEAL_KINDS.include?(kind)
    permitted
  end

  def download_sale_deals_pdf_file
    @sale_deals = @q.result
    sorted_data
    generate_pdf(@sorted_data.as_json, 'Sale Deal', 'pdf.html', 'A4', false, 'sale_deals/index.pdf.erb')
  end

  def download_sale_deals_csv_file
    @sale_deals = @q.result
    header_for_csv = %w[ID Date Customer_Name CNIC PH# Project Size Type Category Form#
                        MS# Stamp Booking_Price Rebate/Own Received_Amount Remaining_Balance
                        Agent External_Remarks Internal_Remarks]
    data_for_csv = get_data_for_sale_deals_csv
    generate_csv(data_for_csv, header_for_csv, 'SaleDeals')
  end

  def show_sale_pdf
    request.format = 'pdf'
    respond_to do |format|
      format.html
      format.pdf do
        render pdf: 'sale_deal-pdf',
               template: 'sale_deals/show.pdf.erb',
               page_size: 'A4',
               orientation: 'Portrait',
               margin: {
                 margin_top: @pos_setting&.pdf_margin_top.to_f,
                 margin_right: @pos_setting&.pdf_margin_right.to_f,
                 margin_bottom: @pos_setting&.pdf_margin_bottom.to_f,
                 margin_left: @pos_setting&.pdf_margin_left.to_f
               },
               encoding: 'UTF-8',
               footer: {
                 right: '[page] of [topage]'
               },
               show_as_html: (params[:debug].present? || false)
      end
    end
  end

  def approve_requested_deal
    @sale_deal.update(status: 'Clear')
    redirect_to request.referrer, notice: 'Sale Deal was approved successfully.'
  end

  def get_setting(setting_name)
    @pos_setting&.extra_settings&.dig(setting_name)&.map(&:downcase) || []
  end

  # Roles whose own deals skip the approval queue. developer? is paired with
  # super_admin? throughout this app (ability.rb, users/_form, _row_menu) — it
  # is the role the dev login holds, and a super_admin?-only test excludes it.
  def auto_approve_deals?
    current_user&.super_admin? || current_user&.developer?
  end
  helper_method :auto_approve_deals?

  def set_stamps
    @stamps = { '0' => 'Seller', '1' => 'Buyer', '2' => 'Seller Free', '3' => 'Seller & Buyer' }
  end
end
