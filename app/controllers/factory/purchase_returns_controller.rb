class Factory::PurchaseReturnsController < ApplicationController
  # Retired: purchase returns live in purchase_returns (see RetiredLegacyScreen).
  include RetiredLegacyScreen::SingleVoucher

  private def retired_resource
    :purchase_return
  end

  before_action :check_access
  before_action :set_purchase_return, only: [:show, :edit, :update, :destroy]
  before_action :set_new_edit_data, only: %i[new edit create update index]
  skip_before_action :verify_authenticity_token, only: [:create, :update]
  include PdfCsvGeneralMethod

  # GET /purchase_returns
  # GET /purchase_returns.json
  def index
    @users = PurchaseSaleDetail.pluck(:user_name).uniq
    @created_at_gteq = DateTime.now-2000
    @created_at_lteq = DateTime.now
    if params[:q].present?
      @created_at_gteq = params[:q][:created_at_gteq] if params[:q][:created_at_gteq].present?
      @created_at_lteq = params[:q][:created_at_lteq] if params[:q][:created_at_lteq].present?
      params[:q][:created_at_lteq] = params[:q][:created_at_lteq].to_date.end_of_day if params[:q][:created_at_lteq].present?
    end

    @q = PurchaseSaleDetail.includes(:purchase_sale_items).joins(:purchase_sale_items).where(transaction_type: 'PurchaseReturn').ransack(params[:q])
    @k = PurchaseSaleDetail.includes(:purchase_sale_items).joins(:purchase_sale_items).where(transaction_type: 'PurchaseReturn').ransack(params[:q])
    if @q.result.count > 0
      @q.sorts = 'id desc' if @q.sorts.empty?
    end
    purchase_return = @q.result
    purchase_return_k = @k.result.distinct("purchase_sale_details.id").pluck(:id)
    @purchase_returns = purchase_return.page(params[:page]).per(100)
    @total_bil = PurchaseSaleDetail.where(id: purchase_return_k).sum(:total_bill)
    @total_am = PurchaseSaleDetail.where(id: purchase_return_k).sum(:amount)
    @total_dis = PurchaseSaleDetail.where(id: purchase_return_k).sum(:discount_price)
    @total_profit = PurchaseSaleItem.where(purchase_sale_detail_id: purchase_return).sum('total_sale_price-total_cost_price')

    download_purchase_return_pdf if params[:purchase_return_pdf].present?
  end

  # GET /purchase_returns/1
  # GET /purchase_returns/1.json
  def show
    @pos_setting=PosSetting.first
    @id = PurchaseSaleDetail.where(created_at: Time.zone.now.beginning_of_day..Time.zone.now.end_of_day).count
    request.format = 'pdf'
      name = @purchase_return.sys_user.name+' Invoice #'+@purchase_return.id.to_s
      respond_to do |format|
        format.html
        format.pdf do
          render pdf: name,
          layout: 'pdf.html',
          page_size: @pos_setting.purchase_sale_detail_show_page_size,
          margin:  {
          		top: @pos_setting.pdf_margin_top.to_f,
              bottom: @pos_setting.pdf_margin_right.to_f,
              left:  @pos_setting.pdf_margin_bottom.to_f,
              right: @pos_setting.pdf_margin_left.to_f
          },
          encoding: "UTF-8",
          show_as_html: true
        end
      end
  end

  # GET /purchase_returns/new
  def new
    session[:redirect_url] = request.referrer
    @purchase_sale_details = PurchaseSaleDetail.all
    @account = current_user.user_account
    @purchase_return = PurchaseSaleDetail.new(order_id:params[:order_id],sys_user_id:params[:sys_user_id])
    @purchase_return.purchase_sale_items.build
  end

  # GET /purchase_returns/1/edit
  def edit
    session[:redirect_url] = request.referrer
    @account = @purchase_return.account_id
    @return_products = Product.where(id:@purchase_return.purchase_sale_items.pluck(:product_id))
  end
  # POST /purchase_returns
  # POST /purchase_returns.json
  def create
    @sysuser= SysUser.find_by_id(purchase_return_params[:sys_user_id]).present? ? SysUser.find_by_id(purchase_return_params[:sys_user_id]) : SysUser.first
    balance = @sysuser.balance
    bill = purchase_return_params[:total_bill].to_f - purchase_return_params[:discount_price].to_f
    fullbalance = (balance.to_f + (bill.to_f)) - purchase_return_params[:amount].to_f
    @time = Time.zone.now
    @purchase_return = PurchaseSaleDetail.new(purchase_return_params)
    @id = PurchaseSaleDetail.where(created_at: Time.zone.now.beginning_of_day..Time.zone.now.end_of_day).count+1
    @purchase_return.voucher_id = @id
    @purchase_return.user_name = current_user.name
    respond_to do |format|
      if @purchase_return.save!
        sale_id_param = params[:purchase_sale_detail].try(:[], :sale_id)
        PaymentBalanceJob.set(wait: 1.minutes).perform_later(current_user.superAdmin.company_type)
        @ledger_book = LedgerBook.new(sys_user_id: @sysuser.id, credit: purchase_return_params[:amount].to_f, debit: (bill), balance: fullbalance, comment:"Purchase Return Voucher #"+ @purchase_return.id.to_s+"  ||  "+(purchase_return_params["created_at(3i)"])+"/"+(purchase_return_params["created_at(2i)"])+"/"+(purchase_return_params["created_at(1i)"])+" "+@time.strftime("at %I:%M%p"), purchase_sale_detail_id: @purchase_return.id, account_id: @purchase_return.account_id)
        @ledger_book.save!
        format.html { redirect_to factory_purchase_returns_path, notice: 'Purchase return was successfully created.' }
        format.json { render :show, status: :created, location: @purchase_return }
      else
        format.html { render :new }
        format.json { render json: @purchase_return.errors, status: :unprocessable_entity }
      end
    end
  end

  # PATCH/PUT /purchase_returns/1
  # PATCH/PUT /purchase_returns/1.json
  def update
    respond_to do |format|
      purchase = Hash.new
      @purchase_return.purchase_sale_items.each do |item|
        purchase[item.product_id] = item.quantity if item.product_id.present?
      end
      @before_products_quantity = @purchase_return.purchase_sale_items.group(:product_id).sum('purchase_sale_items.quantity')
      @before_products_count = @purchase_return.purchase_sale_items.group(:product_id).count
      if @purchase_return.update!(purchase_return_params)
        @purchase_return.purchase_sale_items.update_all('total_cost_price=cost_price*quantity')
        products = @purchase_return.purchase_sale_items.pluck(:product_id,'purchase_sale_items.quantity',:cost_price)
        products.each do |product|
          if purchase[product.first].present?
            product_quantity = purchase[product.first].to_f-product.second.to_f
            productstock = Product.find(product.first)
            if @before_products_quantity[product.first]>product.second.to_f
              cost_price = ((productstock.cost.to_f*(([productstock.stock, 0].max).to_f))+(product.last.to_f*(@before_products_quantity[product.first]-product.second.to_f)))/([productstock.stock, 0].max.to_f+(@before_products_quantity[product.first]-product.second.to_f))
              productstock.update!(stock: productstock.stock + product_quantity,cost:cost_price)
            elsif @before_products_quantity[product.first] < product.second.to_f
              purchase_sale_item = @purchase_return.purchase_sale_items.where(product_id:product.first)
              purchase_sale_item.each do |p|
                p.update(cost_price:((productstock.cost.to_f * @before_products_quantity[product.first].to_f) + ((product.second.to_f - @before_products_quantity[product.first].to_f) * p.cost_price.to_f))/(product.second.to_f))
                p.update(total_cost_price: (p.reload.cost_price.to_f * p.reload.quantity.to_f))
              end
              productstock.update!(stock: productstock.stock + product_quantity)
            end
          end
        end
        @purchase_return.save!
        UserLedgerBookJob.perform_later(current_user.superAdmin.company_type,@purchase_return.sys_user_id)
        AccountPaymentJob.perform_later(current_user.superAdmin.company_type,@purchase_return.account_id)
        if params[:commit]=="Save with Print" and @purchase_return.with_gst.present?
          return redirect_to factory_purchase_return_path(@purchase_return, with_gst:true)
        elsif params[:commit]=="Save with Print"
          return redirect_to factory_purchase_return_path(@purchase_return)
        end
        format.html { redirect_to session.delete(:redirect_url) || request.referer, notice: 'Purchase Return was successfully updated.' }
        format.json { render :show, status: :ok, location: @purchase_return }
      else
        format.html { render :edit }
        format.json { render json: @purchase_return.errors, status: :unprocessable_entity }
      end
    end
  end

  # DELETE /purchase_returns/1
  # DELETE /purchase_returns/1.json
  def destroy
    type = @purchase_return.transaction_type
    @products = Product.where(id: @purchase_return.purchase_sale_items.pluck(:product_id))
    @purchase_return.destroy
    ledger_book = @purchase_return.sys_user.ledger_books.last
    UserLedgerBookJob.perform_later(current_user.superAdmin.company_type, @purchase_return.sys_user_id)
    AccountPaymentJob.perform_later(current_user.superAdmin.company_type, @purchase_return.account_id)
    SalaryDetailJob.perform_later(current_user.superAdmin.company_type, @purchase_return.staff_id)

    respond_to do |format|
      format.html { redirect_to factory_purchase_returns_path, notice: 'Purchase Return was successfully destroyed.' }
      format.json { head :no_content }
      format.js   { render :layout => false }
    end
  end


  private
    # Use callbacks to share common setup or constraints between actions.
    def set_purchase_return
      @purchase_return = PurchaseSaleDetail.find(params[:id])
    end

    def user_type(id)
      SysUser.find(id).user_group
    end

    def set_new_edit_data
      @accounts = Account.all
      @suppliers = SysUser.where(:user_group=>['Supplier','Both','Salesman'])
      @products = Product.all
      @pos_setting = PosSetting.first
    end

    def download_purchase_return_pdf
      generate_pdf(@q.result, 'Purchase Return', 'pdf.html', 'A4', false, 'factory/purchase_returns/index.pdf.erb')
    end

    # Never trust parameters from the scary internet, only allow the white list through.
    def purchase_return_params
        params.require(:purchase_sale_detail).permit(
          :sys_user_id,:transaction_type, :total_bill,:amount, :discount_price, :status, :comment, :voucher_id,
          :created_at, :account_id, :carriage, :loading, :order_id, :created_at, :staff_id, :bill_no, :user_name,
          :destination, :l_c, :g_d, :g_d_type, :g_d_date, :quantity, :dispatched_to, :despatch_date, :job_no,
          :reference_no, :company_name, :with_gst, :party_rent, :purchase_id,:external_comments, purchase_sale_images: [],
          :purchase_sale_items_attributes => [ :id, :purchase_sale_detail_id, :item_id, :product_id, :quantity,
            :cost_price, :sale_price, :status, :comment, :total_cost_price, :total_sale_price, :transaction_type,
            :size_1,:size_2,:size_3,:size_4,:size_5,:size_6,:size_7,:size_8,:size_9,:size_10,:size_11,:size_12,:size_13,
            :discount_price, :purchase_sale_type, :created_at, :expiry_date, :extra_expence, :extra_quantity, :gst,
            :gst_amount, :marla, :square_feet, :_destroy]
        )
    end
end