class Oilstation::SaleReturnsController < ApplicationController
  # Retired: sale returns live in sale_returns (see RetiredLegacyScreen).
  include RetiredLegacyScreen::SingleVoucher

  private def retired_resource
    :sale_return
  end

  include PdfCsvGeneralMethod

  before_action :set_purchase_sale_detail, only: [:pdf_download_for_psd, :show, :edit, :update, :destroy]
  before_action :check_access, except: [:show]
  before_action :set_user, only: %i[new edit create update index]
  before_action :set_new_edit_data, only: %i[new edit index]
  skip_before_action :verify_authenticity_token, only: [:create, :update]

  # GET /sale_returns
  # GET /sale_returns.json
  def index
    @users = PurchaseSaleDetail.pluck(:user_name).uniq
    @created_at_gteq = DateTime.now-2000
    @created_at_lteq = DateTime.now
    if params[:q].present?
      @created_at_gteq = params[:q][:created_at_gteq] if params[:q][:created_at_gteq].present?
      @created_at_lteq = params[:q][:created_at_lteq] if params[:q][:created_at_lteq].present?
      params[:q][:created_at_lteq] = params[:q][:created_at_lteq].to_date.end_of_day if params[:q][:created_at_lteq].present?
    end
    @q = PurchaseSaleDetail.includes(:purchase_sale_items).where(transaction_type: 'SaleReturn').ransack(params[:q])
    @k = PurchaseSaleDetail.includes(:purchase_sale_items).joins(:purchase_sale_items).where(transaction_type: 'SaleReturn').ransack(params[:q])
    purchase_sale_detail = @q.result
    purchase_sale_detail_k = @k.result.distinct("purchase_sale_details.id").pluck(:id)
    @purchase_sale_details = purchase_sale_detail.page(params[:page]).per(100)
    @customer_selected = SysUser.find_by_id(params.dig(:q, :sys_user_id_eq))
    @staffs = Staff.loader_active_staff
    @total_profit= PurchaseSaleItem.where(purchase_sale_detail_id: purchase_sale_detail ).sum('total_sale_price-total_cost_price')
    @total_bil = PurchaseSaleDetail.where(id: purchase_sale_detail_k).sum(:total_bill)
    @total_am = PurchaseSaleDetail.where(id: purchase_sale_detail_k).sum(:amount)
    @total_dis=PurchaseSaleDetail.where(id: purchase_sale_detail_k).sum(:discount_price)

    @sale_returns = @q.result.order('id desc').page(params[:page]).per(50)
    @total_bill = @q.result.sum(:total_bill)
    @total_dicount = @q.result.sum(:discount_price)
    @total_amount = @q.result.sum(:amount)



    if params[:return_submit].present? || params[:submit_pdf_staff_without].present? || params[:submit_pdf_staff_without_bulk].present? || params[:email].present?

      product_id= params[:q][:purchase_sale_items_product_product_id].present? ? params[:q][:purchase_sale_items_product_product_id] : @products
      @sys_users = SysUser.all
      sys_user_id = params[:q][:sys_user_id_eq].present? ? params[:q][:sys_user_id_eq] : @sys_users
      staff =  params[:q][:staff_id_eq] if params[:q][:staff_id_eq].present?
      user_name =  params[:q][:user_name_eq] if params[:q][:user_name_eq].present?
      if params[:return_submit].present?  || params[:submit_pdf_staff_without].present? || params[:submit_pdf_staff_without_bulk].present?
        if staff
          if user_name
            @products_sale_price = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(transaction_type: "SaleReturn").where('purchase_sale_items.product_id':product_id).where(sys_user_id: sys_user_id,  'purchase_sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn",staff_id: staff, user_name: user_name).group(:title).average('purchase_sale_items.sale_price')
            @products_sale = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(transaction_type: "SaleReturn").where('purchase_sale_items.product_id':product_id).where(sys_user_id: sys_user_id,  'purchase_sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn",staff_id: staff, user_name: user_name).group(:title).sum(:total_sale_price)
            @products_sale_count = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(transaction_type: "SaleReturn").where('purchase_sale_items.product_id':product_id).where(sys_user_id: sys_user_id, 'purchase_sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn",staff_id: staff, user_name: user_name).group(:title).sum('purchase_sale_items.quantity')
            @products_sale_total = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(transaction_type: "SaleReturn").where('purchase_sale_items.product_id':product_id).where(sys_user_id: sys_user_id, 'purchase_sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn",staff_id: staff, user_name: user_name).sum(:total_sale_price)
            @products_group = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(sys_user_id: sys_user_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn",staff_id: staff, user_name: user_name).group(:title).sum('purchase_sale_items.quantity')
            @products_group_count = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(sys_user_id: sys_user_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn",staff_id: staff, user_name: user_name).sum('purchase_sale_items.quantity')
          
          else
            @products_sale_price = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(transaction_type: "SaleReturn").where('purchase_sale_items.product_id':product_id).where(sys_user_id: sys_user_id,  'purchase_sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn",staff_id: staff).group(:title).average(:sale_price)
            @products_sale = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(transaction_type: "SaleReturn").where('purchase_sale_items.product_id':product_id).where(sys_user_id: sys_user_id,  'purchase_sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn",staff_id: staff).group(:title).sum(:total_sale_price)
            @products_count = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(transaction_type: "SaleReturn").where('purchase_sale_items.product_id':product_id).where(sys_user_id: sys_user_id, 'purchase_sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn",staff_id: staff).group(:title).sum('purchase_sale_items.quantity')
            @products_sale_total = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(transaction_type: "SaleReturn").where('purchase_sale_items.product_id':product_id).where(sys_user_id: sys_user_id, 'purchase_sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn",staff_id: staff).sum(:total_sale_price)
            @products_group = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(sys_user_id: sys_user_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn",staff_id: staff).group(:title).sum('purchase_sale_items.quantity')
            @products_group_count = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(sys_user_id: sys_user_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn",staff_id: staff).sum('purchase_sale_items.quantity')
          
          end
        else
          if user_name
            @products_sale_price = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(transaction_type: "SaleReturn").where('purchase_sale_items.product_id':product_id).where(sys_user_id: sys_user_id,  'purchase_sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn", user_name: user_name).group(:title).average('purchase_sale_items.sale_price')
            @products_sale = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(transaction_type: "SaleReturn").where('purchase_sale_items.product_id':product_id).where(sys_user_id: sys_user_id,  'purchase_sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn", user_name: user_name).group(:title).sum(:total_sale_price)
            @products_count = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(transaction_type: "SaleReturn").where('purchase_sale_items.product_id':product_id).where(sys_user_id: sys_user_id, 'purchase_sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn", user_name: user_name).group(:title).sum('purchase_sale_items.quantity')
            @products_sale_total = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(transaction_type: "SaleReturn").where('purchase_sale_items.product_id':product_id).where(sys_user_id: sys_user_id, 'purchase_sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn", user_name: user_name).sum(:total_sale_price)
            @products_group = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(sys_user_id: sys_user_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn", user_name: user_name).group(:title).sum('purchase_sale_items.quantity')
            @products_group_count = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(sys_user_id: sys_user_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn", user_name: user_name).sum('purchase_sale_items.quantity')
          
          else
            @products_sale_price = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(transaction_type: "SaleReturn").where('purchase_sale_items.product_id':product_id).where(sys_user_id: sys_user_id,  'purchase_sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn").group(:title).average('purchase_sale_items.sale_price')
            @products_sale = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(transaction_type: "SaleReturn").where('purchase_sale_items.product_id':product_id).where(sys_user_id: sys_user_id,  'purchase_sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn").group(:title).sum(:total_sale_price)
            @products_count = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(transaction_type: "SaleReturn").where('purchase_sale_items.product_id':product_id).where(sys_user_id: sys_user_id, 'purchase_sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn").group(:title).sum('purchase_sale_items.quantity')
            @products_sale_total = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(transaction_type: "SaleReturn").where('purchase_sale_items.product_id':product_id).where(sys_user_id: sys_user_id, 'purchase_sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn").sum(:total_sale_price)
             @products_group = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(sys_user_id: sys_user_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn").group(:title).sum('purchase_sale_items.quantity')
            @products_group_count = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(sys_user_id: sys_user_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn").sum('purchase_sale_items.quantity')
          
          end
        end
        if user_name
          @product_carriage = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(sys_user_id: sys_user_id,'purchase_sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn",staff_id: staff, user_name: user_name).sum(:carriage)
          @product_loading = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(sys_user_id: sys_user_id,'purchase_sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn",staff_id: staff, user_name: user_name).sum(:loading)
        else
          @product_carriage = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(sys_user_id: sys_user_id,'purchase_sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn",staff_id: staff).sum(:carriage)
          @product_loading = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(sys_user_id: sys_user_id,'purchase_sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn",staff_id: staff).sum(:loading)
        end

      end
      pdf_title1 = '['+(PurchaseSaleDetail.where(id:@purchase_sale_details.ids).joins(:sys_user).pluck('name').uniq.join(' '))+']'+@created_at_gteq.to_s+'-'+@created_at_lteq.to_s
      if params[:return_submit] == "Total Sale Return PDF A4"
        generate_pdf(@purchase_sale_details, pdf_title1, 'pdf.html', 'A4', false, 'mobileshop/sale_returns/index')
      elsif params[:return_submit] == "Total Sale Return PDF A8"
        generate_pdf(@purchase_sale_details, pdf_title1, 'pdf.html', 'A8', true, 'mobileshop/sale_returns/index')
      elsif params[:submit_pdf_staff_without_bulk].present?
        @purchase_sale_details_pdf = @q.result
        pdf_title = "Total Sale Return Bulk PDF - #{@created_at_gteq}-#{@created_at_lteq}"
        generate_pdf(@purchase_sale_details_pdf, pdf_title, 'invoice_bulk.pdf', 'A4', false, 'mobileshop/sale_returns/index')
      else 
        @purchase_sale_details_pdf = @q.result
        pdf_title = "Index Batha PDF - #{@created_at_gteq}-#{@created_at_lteq}"
        generate_pdf( @purchase_sale_details_pdf, pdf_title, 'index_batha.pdf', 'A4', false, 'mobileshop/sale_returns/index')
    
      end
    end

    download_sale_returns_pdf_file if params[:pdf].present?
  end

  # GET /sale_returns/1
  # GET /sale_returns/1.json
  def show
    if params[:pdf].present?
      @pos_setting = PosSetting.first
      @id=PurchaseSaleDetail.where(created_at: Time.zone.now.beginning_of_day..Time.zone.now.end_of_day).count
      request.format = 'pdf'
      name = @sale_return.sys_user.name+' Invoice #'+@sale_return.id.to_s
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
  end

  # GET /sale_returns/new
  def new
    session[:redirect_url] = request.referrer
    @purchase_sale_details = PurchaseSaleDetail.all
    @account = current_user.user_account
    if params[:sale_id].present?
      psd = PurchaseSaleDetail.find(params[:sale_id])
      prod_id = psd.purchase_sale_items.pluck(:product_id)
      @products = Product.where(id: prod_id)
      @sale_return = PurchaseSaleDetail.new(sys_user_id: psd.sys_user_id, account_id: psd.id, reference_no: psd.id)
    else
      @sale_return = PurchaseSaleDetail.new
    end
    @sale_return.purchase_sale_items.build
  end

  # GET /sale_returns/1/edit
  def edit
    session[:redirect_url] = request.referrer
    @account = @sale_return.account_id
    @return_products = Product.where(id:@sale_return.purchase_sale_items.pluck(:product_id))
  end

  # POST /sale_returns
  # POST /sale_returns.json
  def create
    @sysuser = SysUser.find_by_id(purchase_sale_detail_params[:sys_user_id]).present? ? SysUser.find_by_id(purchase_sale_detail_params[:sys_user_id]) : SysUser.first
    balance = @sysuser.balance
    bill = purchase_sale_detail_params[:total_bill].to_f-purchase_sale_detail_params[:discount_price].to_f

    fullbalance = (balance.to_f+(bill.to_f))-purchase_sale_detail_params[:amount].to_f
    @time = Time.zone.now
    @purchase_sale_detail = PurchaseSaleDetail.new(purchase_sale_detail_params)
    @id=PurchaseSaleDetail.where(created_at: Time.zone.now.beginning_of_day..Time.zone.now.end_of_day).count+1
    @purchase_sale_detail.voucher_id= @id
    @purchase_sale_detail.user_name= current_user.name
    respond_to do |format|
      if @purchase_sale_detail.save!
        PaymentBalanceJob.set(wait: 1.minutes).perform_later(current_user.superAdmin.company_type)
        @purchase_sale_detail.purchase_sale_items.each do |purchase|
          product=purchase.product
        end
          @ledger_book = LedgerBook.new(sys_user_id: @sysuser.id,debit:purchase_sale_detail_params[:amount].to_f,credit:(bill),balance:fullbalance,comment:"Return Voucher #"+@purchase_sale_detail.id.to_s+"  ||  "+(purchase_sale_detail_params["created_at(3i)"])+"/"+(purchase_sale_detail_params["created_at(2i)"])+"/"+(purchase_sale_detail_params["created_at(1i)"])+" "+@time.strftime("at %I:%M%p"),purchase_sale_detail_id: @purchase_sale_detail.id,account_id: @purchase_sale_detail.account_id)
          @ledger_book.save!
          format.html { redirect_to mobileshop_sale_returns_path, notice: 'Sale Return was successfully created.' }
        format.json { render :show, status: :created, location: @purchase_sale_detail }
      else
        format.html { render :new }
        format.json { render json: @purchase_sale_detail.errors, status: :unprocessable_entity }
      end
    end
  end

  def dynamic_pdf
    @purchase_sale_detail = PurchaseSaleDetail.find(params[:purchase_sale_detail_id])
    request.format = 'pdf'
    respond_to do |format|
      format.pdf do
        print_pdf('invoice', nil,'A4')
      end
    end
  end

  # PATCH/PUT /sale_returns/1
  # PATCH/PUT /sale_returns/1.json
  def update
    @pos_setting=PosSetting.first
    respond_to do |format|
      purchase=Hash.new
      @sale_return.purchase_sale_items.each do |item|
        purchase[item.product_id]=item.quantity if item.product_id.present?
      end
      before_update_carriage_loading = @sale_return.carriage+@sale_return.loading
      @before_products_cost = @sale_return.purchase_sale_items.group(:product_id).sum(:cost_price)
      @before_products_quantity = @sale_return.purchase_sale_items.group(:product_id).sum('purchase_sale_items.quantity')
      @before_products_count = @sale_return.purchase_sale_items.group(:product_id).count
      product_list = Product.where(id: @sale_return.purchase_sale_items.pluck(:product_id))
      if @sale_return.update!(purchase_sale_detail_params)
          @sale_return.purchase_sale_items.each do |purchase|
            product=purchase.product
          end
          products=@sale_return.purchase_sale_items.pluck(:product_id,'purchase_sale_items.quantity',:cost_price)
          products.each do |product|
            if purchase[product.first].present?
              product_quantity = product.second.to_f-purchase[product.first].to_f
              productstock = Product.find(product.first)
              productstock.update!(stock: productstock.stock.to_f+product_quantity)
            end
          end

          UserLedgerBookJob.perform_later(current_user.superAdmin.company_type,@sale_return.sys_user_id)
          AccountPaymentJob.perform_later(current_user.superAdmin.company_type,@sale_return.account_id)
          SalaryDetailJob.perform_later(current_user.superAdmin.company_type,@sale_return.staff_id)

          format.html { redirect_to mobileshop_sale_returns_path, notice: 'Sale Return was successfully updated.' }
          format.json { render :show, status: :ok, location: @sale_return }
      else
        format.html { render :edit }
        format.json { render json: @purchase_sale_detail.errors, status: :unprocessable_entity }
      end
    end
  end

  # DELETE /sale_returns/1
  # DELETE /sale_returns/1.json
  def destroy
    type = @sale_return.transaction_type
    @products = Product.where(id: @sale_return.purchase_sale_items.pluck(:product_id))
    @sale_return.destroy
    ledger_book = @sale_return.sys_user.ledger_books.last
    UserLedgerBookJob.perform_later(current_user.superAdmin.company_type,@sale_return.sys_user_id)
    AccountPaymentJob.perform_later(current_user.superAdmin.company_type,@sale_return.account_id)
    SalaryDetailJob.perform_later(current_user.superAdmin.company_type,@sale_return.staff_id)

      respond_to do |format|
        format.html { redirect_to mobileshop_sale_returns_path, notice: 'Sale Return was successfully destroyed.' }
        format.json { head :no_content }
        # format.js   { render :layout => false }
      end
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
    @q = PaperTrail::Version.where(item_id:PurchaseSaleDetail.where(transaction_type: params[:type]),item_type:'PurchaseSaleDetail').order('created_at desc').ransack(params[:q])
    @purchase_sale_logs = @q.result.page(params[:page])
    if @purchase_sale_logs.blank?
      @q = PaperTrail::Version.where(item_type:'PurchaseSaleDetail').order('created_at desc').ransack(params[:q])
      @purchase_sale_logs = @q.result.page(params[:page])
    end
    respond_to do |format|
      format.js
    end
  end

  private
    # Use callbacks to share common setup || constraints between actions.
    def set_purchase_sale_detail
      @sale_return = PurchaseSaleDetail.find(params[:id])
    end

    def user_type(id)
      SysUser.find(id).user_group
    end

    def set_new_edit_data
      @departments= Department.all
      @customers = SysUser.where(:user_group=>['Customer','Both','Salesman'])
      @products = Product.all
      @orders = Order.all
      @pos_setting = PosSetting.first
      @accounts = Account.all
      @items=Item.all
    end

    def set_user
      created_by_ids = current_user&.created_by_ids_list_to_view
      roles_mask = current_user&.allowed_to_view_roles_mask_for
      @users = User.where(roles_mask: roles_mask).where('company_type=? || created_by_id=?', current_user&.company_type,
                                                        created_by_ids)
    end

    def download_sale_returns_pdf_file
      @data = @q.result
      generate_pdf(@data, "Sale-Returns-#{@data.count}-#{DateTime.now.strftime('%d-%m-%Y-%H-%M')}",
                   'pdf.html', 'A4', false, 'mobileshop/sale_returns/sale_return_index.pdf.erb')
    end

    # Never trust parameters from the scary internet, only allow the white list through.
    def purchase_sale_detail_params
        params.require(:purchase_sale_detail).permit(
          :sys_user_id,
          :transaction_type,
          :total_bill,
          :amount,
          :discount_price,
          :status, :comment,
          :voucher_id,
          :created_at,
          :account_id,
          :carriage,
          :loading,
          :order_id,
          :created_at,
          :staff_id,
          :bill_no,
          :user_name,
          :destination,
          :l_c,
          :g_d,
          :g_d_type,
          :g_d_date,
          :quantity,
          :dispatched_to,
          :despatch_date,
          :job_no,
          :reference_no,
          :company_name,
          :with_gst,
          :party_rent,
          :purchase_id,
          :external_comments,
          :deposit_type,
          purchase_sale_images: [],
          :purchase_sale_items_attributes => [
            :id,
            :purchase_sale_detail_id,
            :item_id,
            :product_id,
            :quantity,
            :cost_price,
            :sale_price,
            :status,
            :comment,
            :total_cost_price,
            :total_sale_price,
            :transaction_type,
            :size_1,:size_2,:size_3,:size_4,:size_5,:size_6,:size_7,:size_8,:size_9,:size_10,:size_11,:size_12,:size_13,
            :discount_price,
            :purchase_sale_type,
            :created_at,
            :expiry_date,
            :extra_expence,
            :extra_quantity,
            :gst,
            :gst_amount,
            :marla,
            :square_feet,
            :_destroy
          ],
          :expense_entries_attributes => [
            :id,
            :expense_id,
            :amount,
            :comment,
            :status,
            :account_id,
            :expense_type_id,
            :expenseable_type,
            :expenseable_id,
            :_destroy
          ],
          :product_warranties_attributes => [
            :id,
            :purchase_sale_detail_id,
            :product_id,
            :serial,
            :created_at,
            :_destroy
          ],
          follow_ups_attributes: [
            :id,
            :reminder_type,
            :task_type,
            :priority,
            :created_by,
            :assigned_to_id,
            :date,
            :comment,
            :followable_id,
            :followable_type
          ]
        )
    end
end