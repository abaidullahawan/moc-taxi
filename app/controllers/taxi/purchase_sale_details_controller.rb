class Taxi::PurchaseSaleDetailsController < ApplicationController
  # Taxi still books and lists on purchase_sale_details (legacy table), unlike
  # POS tenants that moved to Sale / v2 sales_invoices (RetiredLegacyScreen).

  include TaxiRouteLineFields
  include PrefillsTransactionDate
  include SaleOtherPaymentsForPurchaseSale
  before_action :ensure_public_show_tenant, only: :show
  before_action :set_purchase_sale_detail, only: %i[pdf_download_for_psd show edit update destroy]
  before_action :check_access, except: [:show]
  before_action :set_user, only: %i[new edit]
  skip_before_action :authenticate_user!, only: [:show]
  skip_before_action :verify_authenticity_token, only: %i[create update]
  skip_after_action :set_request_referrer, only: :index
  # GET /purchase_sale_details
  # GET /purchase_sale_details.json
  def index
    merge_stashed_export_params! if params[:export_token].present?

    @users = PurchaseSaleDetail.pluck(:user_name).uniq
    @products = Product.all
    @items = Item.all
    @orders = Order.all
    @accounts = Account.all
    @created_at_gteq = DateTime.now-2000
    @created_at_lteq = DateTime.now
    @transaction_type_logs = params[:sale].present? ? 'Sale' : 'Purchase'
    if params[:q].present?
      split_combined_created_at_range!(params[:q])
      @created_at_gteq = params[:q][:created_at_gteq] if params[:q][:created_at_gteq].present?
      @created_at_lteq = params[:q][:created_at_lteq] if params[:q][:created_at_lteq].present?
      params[:q][:created_at_lteq] = params[:q][:created_at_lteq].to_date.end_of_day if params[:q][:created_at_lteq].present?
      params[:q][:purchase_sale_items_expiry_date_gteq] = params[:q][:purchase_sale_items_expiry_date_gteq].to_date.beginning_of_day if params[:q][:purchase_sale_items_expiry_date_gteq].present? && !params[:alert].present?
      params[:q][:purchase_sale_items_expiry_date_lteq] = params[:q][:purchase_sale_items_expiry_date_lteq].to_date.end_of_day if params[:q][:purchase_sale_items_expiry_date_lteq].present? && !params[:alert].present?
    end
    # Join items for ransack line filters (product, tour date, etc.).
    transaction_type =
      if params[:sale].present?
        'Sale'
      elsif params[:return].present?
        'SaleReturn'
      else
        'Purchase'
      end
    sale_index_scope = PurchaseSaleDetail.includes(:purchase_sale_items).joins(:purchase_sale_items).where(transaction_type: transaction_type)
    @q = sale_index_scope.ransack(params[:q])
    if @q.result.count > 0 && @q.sorts.empty?
      @q.sorts = 'id desc'
    end

    @k = sale_index_scope.ransack(params[:q])
    # Full filtered voucher id list (CSV, Company Bill, footer totals).
    purchase_sale_detail_k = @k.result.reorder(nil).distinct.pluck('purchase_sale_details.id')
    @purchase_sale_detail_k = purchase_sale_detail_k
    @taxi_sale_index_by_ride = taxi_sale_index_line_by_ride?
    @purchase_sale_details = paginated_taxi_sale_index_details(purchase_sale_detail_k)
    @taxi_sale_ride_items =
      if @taxi_sale_index_by_ride
        paginated_taxi_sale_ride_items(purchase_sale_detail_k)
      end
    page_records = @taxi_sale_index_by_ride ? @taxi_sale_ride_items : @purchase_sale_details
    populate_sale_other_payment_index_vars_if_sale_list!(page_records, purchase_sale_detail_k)
    @suppliers = SysUser.where(user_group: %i[Supplier Both Own])
    @customers = SysUser.where(user_group: %i[Customer Supplier Both Salesman])
    @staffs = Staff.loader_active_staff
    @taxi_driver_staffs = Staff.driver_active_staff if @taxi_sale_routes_list
    populate_taxi_routes_footer_totals!(purchase_sale_detail_k) if @taxi_sale_routes_list
    @total_bil = PurchaseSaleDetail.where(id: purchase_sale_detail_k).sum(:total_bill)
    @total_am = PurchaseSaleDetail.where(id: purchase_sale_detail_k).sum(:amount)
    @total_dis =PurchaseSaleDetail.where(id: purchase_sale_detail_k).sum(:discount_price)
    # Use filtered voucher ids (not a joined relation that duplicated rows).
    @total_profit = PurchaseSaleItem.where(purchase_sale_detail_id: purchase_sale_detail_k).sum('total_sale_price-total_cost_price')

    if params[:purchase_submit].present? or params[:sale_submit].present?
      q = params[:q].presence || {}
      product_id= q[:purchase_sale_items_product_product_id].present? ? q[:purchase_sale_items_product_product_id] : @products
      item_id= q[:purchase_sale_items_item_item_id].present? ? q[:purchase_sale_items_item_item_id] : @items
      @sys_users = SysUser.all
      sys_user_id = q[:sys_user_id_eq].present? ? q[:sys_user_id_eq] : @sys_users
      staff =  q[:staff_id_eq] if q[:staff_id_eq].present?
      user_name =  q[:user_name_eq] if q[:user_name_eq].present?
      if params[:sale_submit].present?
        if staff
          if user_name
            @products_sale_price = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(transaction_type: "Sale").where('purchase_sale_items.product_id':product_id).where(sys_user_id: sys_user_id,  'purchase_sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "Sale",staff_id: staff, user_name: user_name).group(:title).average('purchase_sale_items.sale_price')
            @products_sale = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(transaction_type: "Sale").where('purchase_sale_items.product_id':product_id).where(sys_user_id: sys_user_id,  'purchase_sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "Sale",staff_id: staff, user_name: user_name).group(:title).sum(:total_sale_price)
            @products_sale_count = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(transaction_type: "Sale").where('purchase_sale_items.product_id':product_id).where(sys_user_id: sys_user_id, 'purchase_sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "Sale",staff_id: staff, user_name: user_name).group(:title).sum('purchase_sale_items.quantity')
            @products_sale_total = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(transaction_type: "Sale").where('purchase_sale_items.product_id':product_id).where(sys_user_id: sys_user_id, 'purchase_sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "Sale",staff_id: staff, user_name: user_name).sum(:total_sale_price)
          else
            @products_sale_price = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(transaction_type: "Sale").where('purchase_sale_items.product_id':product_id).where(sys_user_id: sys_user_id,  'purchase_sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "Sale",staff_id: staff).group(:title).average(:sale_price)
            @products_sale = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(transaction_type: "Sale").where('purchase_sale_items.product_id':product_id).where(sys_user_id: sys_user_id,  'purchase_sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "Sale",staff_id: staff).group(:title).sum(:total_sale_price)
            @products_count = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(transaction_type: "Sale").where('purchase_sale_items.product_id':product_id).where(sys_user_id: sys_user_id, 'purchase_sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "Sale",staff_id: staff).group(:title).sum('purchase_sale_items.quantity')
            @products_sale_total = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(transaction_type: "Sale").where('purchase_sale_items.product_id':product_id).where(sys_user_id: sys_user_id, 'purchase_sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "Sale",staff_id: staff).sum(:total_sale_price)
          end
        else
          if user_name
            @products_sale_price = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(transaction_type: "Sale").where('purchase_sale_items.product_id':product_id).where(sys_user_id: sys_user_id,  'purchase_sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "Sale", user_name: user_name).group(:title).average('purchase_sale_items.sale_price')
            @products_sale = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(transaction_type: "Sale").where('purchase_sale_items.product_id':product_id).where(sys_user_id: sys_user_id,  'purchase_sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "Sale", user_name: user_name).group(:title).sum(:total_sale_price)
            @products_count = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(transaction_type: "Sale").where('purchase_sale_items.product_id':product_id).where(sys_user_id: sys_user_id, 'purchase_sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "Sale", user_name: user_name).group(:title).sum('purchase_sale_items.quantity')
            @products_sale_total = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(transaction_type: "Sale").where('purchase_sale_items.product_id':product_id).where(sys_user_id: sys_user_id, 'purchase_sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "Sale", user_name: user_name).sum(:total_sale_price)
          else
            @products_sale_price_items = PurchaseSaleDetail.joins(purchase_sale_items: :item).where(transaction_type: "Sale").where('purchase_sale_items.item_id':item_id).where(sys_user_id: sys_user_id,  'purchase_sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "Sale").group(:title).average('purchase_sale_items.sale_price')
            @products_sale_items = PurchaseSaleDetail.joins(purchase_sale_items: :item).where(transaction_type: "Sale").where('purchase_sale_items.item_id':item_id).where(sys_user_id: sys_user_id,  'purchase_sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "Sale").group(:title).sum(:total_sale_price)
            @products_count_items = PurchaseSaleDetail.joins(purchase_sale_items: :item).where(transaction_type: "Sale").where('purchase_sale_items.item_id':item_id).where(sys_user_id: sys_user_id, 'purchase_sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "Sale").group(:title).sum('purchase_sale_items.quantity')
            @products_sale_total_items = PurchaseSaleDetail.joins(purchase_sale_items: :item).where(transaction_type: "Sale").where('purchase_sale_items.item_id':item_id).where(sys_user_id: sys_user_id, 'purchase_sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "Sale").sum(:total_sale_price)

            @products_sale_price = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(transaction_type: "Sale").where('purchase_sale_items.product_id':product_id).where(sys_user_id: sys_user_id,  'purchase_sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "Sale").group(:title).average('purchase_sale_items.sale_price')
            @products_sale = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(transaction_type: "Sale").where('purchase_sale_items.product_id':product_id).where(sys_user_id: sys_user_id,  'purchase_sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "Sale").group(:title).sum(:total_sale_price)
            @products_count = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(transaction_type: "Sale").where('purchase_sale_items.product_id':product_id).where(sys_user_id: sys_user_id, 'purchase_sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "Sale").group(:title).sum('purchase_sale_items.quantity')
            @products_sale_total = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(transaction_type: "Sale").where('purchase_sale_items.product_id':product_id).where(sys_user_id: sys_user_id, 'purchase_sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "Sale").sum(:total_sale_price)
          end
        end
        if user_name
          @product_carriage = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(sys_user_id: sys_user_id,'purchase_sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "Sale",staff_id: staff, user_name: user_name).sum(:carriage)
          @product_loading = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(sys_user_id: sys_user_id,'purchase_sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "Sale",staff_id: staff, user_name: user_name).sum(:loading)
        else
          @product_carriage = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(sys_user_id: sys_user_id,'purchase_sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "Sale",staff_id: staff).sum(:carriage)
          @product_loading = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(sys_user_id: sys_user_id,'purchase_sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "Sale",staff_id: staff).sum(:loading)
        end
      end
      if params[:purchase_submit] == "Total Purchase PDF A4" or params[:sale_submit] == "Total Sale PDF A4" || params[:sale_submit].eql?("Simple-Sale-Details") || params[:sale_submit].eql?("Company-Bill")
        respond_to do |format|
          request.format = 'pdf'
          format.html
          format.pdf do
            @pos_setting=PosSetting.first
            if params[:sale_submit].eql?("Company-Bill")
              psd_ids = company_bill_psd_ids(purchase_sale_detail_k)
              @purchase_sale_details = taxi_sale_index_ordered_records(
                psd_ids,
                includes: [:sys_user, { purchase_sale_items: :product }]
              )
              populate_sale_other_payment_index_vars!(psd_ids, psd_ids)
              assign_psd_index_totals!(psd_ids)
              @sar_to_pkr_rate = fetch_sar_to_pkr_rate
              @previous_balance_sar = fetch_previous_balance_sar
              @skip_pdf_header = true
            elsif params[:sale_submit].eql?("Simple-Sale-Details")
              @purchase_sale_details = taxi_sale_index_ordered_records(
                purchase_sale_detail_k,
                includes: [:sys_user, { purchase_sale_items: :product }]
              )
              @skip_pdf_header = true
            elsif params[:sale_submit] == "Total Sale PDF A4"
              assign_sale_export_records!(purchase_sale_detail_k)
            end
            pdf_name = params[:sale_submit].eql?("Company-Bill") ? company_bill_pdf_download_name(@purchase_sale_details) : sale_list_pdf_download_name(@purchase_sale_details)
            rider_details_pdf = params[:sale_submit].eql?("Simple-Sale-Details")
            company_bill_pdf = params[:sale_submit].eql?("Company-Bill")
            styled_sale_pdf = rider_details_pdf || company_bill_pdf
            pdf_margin_opts =
              if styled_sale_pdf
                PosBrandingWickedPdf.margins(@pos_setting)
              else
                { margin: { top: 0, bottom: 0, left: 0, right: 0 } }
              end
            render pdf: pdf_name,
            layout: 'pdf.html',
            page_size: 'A4',
            **pdf_margin_opts,
            encoding: "UTF-8",
            footer:
              if styled_sale_pdf
                PosBrandingWickedPdf.footer_for_pdf(@pos_setting)
              else
                { right: '[page] of [topage]' }
              end,
            show_as_html: (params[:debug].present? || false)
          end
        end
      else
        respond_to do |format|
          request.format = 'pdf'
          format.html
          format.pdf do
            @pos_setting=PosSetting.first
            render pdf: '['+(PurchaseSaleDetail.where(id:purchase_sale_detail_ids_from(@purchase_sale_details)).joins(:sys_user).pluck('name').uniq.join(' '))+']'+@created_at_gteq.to_s+'-'+@created_at_lteq.to_s,
            layout: 'pdf.html',
            page_size: 'A8',
            margin_top: '0',
            margin_right: '0',
            margin_bottom: '0',
            margin_left: '0',
            encoding: "UTF-8",
            show_as_html: true
          end
        end
      end
      return
    end
    return unless params[:csv].present?

    csv_file_of_sale_day
    return
  end

  def purchase_sale_details_return
    @users=PurchaseSaleDetail.pluck(:user_name).uniq
    @pos_type_batha=pos_type_batha
    @products=Product.all
    @items=Item.all
    @created_at_gteq = DateTime.now-2000
    @created_at_lteq = DateTime.now
    if params[:q].present?
      split_combined_created_at_range!(params[:q])
      @created_at_gteq = params[:q][:created_at_gteq] if params[:q][:created_at_gteq].present?
      @created_at_lteq = params[:q][:created_at_lteq] if params[:q][:created_at_lteq].present?
      params[:q][:created_at_lteq] = params[:q][:created_at_lteq].to_date.end_of_day if params[:q][:created_at_lteq].present?
      @title = params[:q][:purchase_sale_items_product_id_eq]
      @item_title = params[:q][:purchase_sale_items_item_id_eq]
      @name = params[:q][:sys_user_id_eq]
      @staff = params[:q][:staff_id_eq]
    end

    @orders=Order.all
    if params[:purchase_sale_details].present?
      @q = PurchaseSaleDetail.includes(:purchase_sale_items).joins(:purchase_sale_items).where(:transaction_type=>"SaleReturn").ransack(params[:q])
      @k = PurchaseSaleDetail.includes(:purchase_sale_items).joins(:purchase_sale_items).where(:transaction_type=>"SaleReturn").ransack(params[:q])
    else
      @q = PurchaseSaleDetail.includes(:purchase_sale_items).joins(:purchase_sale_items).where(:transaction_type=>"SaleReturn").ransack(params[:q])
      @k = PurchaseSaleDetail.includes(:purchase_sale_items).joins(:purchase_sale_items).where(:transaction_type=>"SaleReturn").ransack(params[:q])
      @accounts=Account.all
    end
    if @q.result.count > 0
      @q.sorts = 'id desc' if @q.sorts.empty?
    end
    purchase_sale_detail = @q.result
    purchase_sale_detail_k = @k.result.distinct("purchase_sale_details.id").pluck(:id)
    @purchase_sale_details = purchase_sale_detail.page(params[:page]).per(50)
    @suppliers=SysUser.where(:user_group=>['Supplier','Both', 'Own'])
    @customers=SysUser.where(:user_group=>['Customer','Supplier','Both','Salesman'])
    @staffs=Staff.loader_active_staff
    @staffs=Staff.all if pos_setting_sys_type=="HousingScheme"
    @total_bil = PurchaseSaleDetail.where(id: purchase_sale_detail_k).sum(:total_bill)
    @total_am = PurchaseSaleDetail.where(id: purchase_sale_detail_k).sum(:amount)
    @total_dis=PurchaseSaleDetail.where(id: purchase_sale_detail_k).sum(:discount_price)
    @total_profit= PurchaseSaleItem.where(purchase_sale_detail_id: purchase_sale_detail ).sum('total_sale_price-total_cost_price')

      if params[:purchase_submit].present? or params[:sale_submit].present?
        product_id= params[:q][:purchase_sale_items_product_product_id].present? ? params[:q][:purchase_sale_items_product_product_id] : @products
        @sys_users = SysUser.all
        sys_user_id = params[:q][:sys_user_id_eq].present? ? params[:q][:sys_user_id_eq] : @sys_users
        staff =  params[:q][:staff_id_eq] if params[:q][:staff_id_eq].present?
        user_name =  params[:q][:user_name_eq] if params[:q][:user_name_eq].present?
        if params[:sale_submit].present?
          # @products_sale =  PurchaseSaleItem.joins(:product).where(product_id:product_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day).group(:title).sum(:total_sale_price)
          # @products_sale_total =  PurchaseSaleItem.joins(:product).where(product_id:product_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day).sum(:total_sale_price)
          # @products_count = PurchaseSaleItem.joins(:product).where(product_id:product_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "Sale").group(:title).sum('purchase_sale_items.quantity')
          if staff
            if user_name
              @products_sale_price = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(transaction_type: "SaleReturn").where('purchase_sale_items.product_id':product_id).where(sys_user_id: sys_user_id,  'purchase_sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn",staff_id: staff, user_name: user_name).group(:title).average('purchase_sale_items.sale_price')
              @products_sale = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(transaction_type: "SaleReturn").where('purchase_sale_items.product_id':product_id).where(sys_user_id: sys_user_id,  'purchase_sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn",staff_id: staff, user_name: user_name).group(:title).sum(:total_sale_price)
              @products_sale_count = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(transaction_type: "SaleReturn").where('purchase_sale_items.product_id':product_id).where(sys_user_id: sys_user_id, 'purchase_sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn",staff_id: staff, user_name: user_name).group(:title).sum('purchase_sale_items.quantity')
              @products_sale_total = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(transaction_type: "SaleReturn").where('purchase_sale_items.product_id':product_id).where(sys_user_id: sys_user_id, 'purchase_sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn",staff_id: staff, user_name: user_name).sum(:total_sale_price)
            else
              @products_sale_price = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(transaction_type: "SaleReturn").where('purchase_sale_items.product_id':product_id).where(sys_user_id: sys_user_id,  'purchase_sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn",staff_id: staff).group(:title).average(:sale_price)
              @products_sale = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(transaction_type: "SaleReturn").where('purchase_sale_items.product_id':product_id).where(sys_user_id: sys_user_id,  'purchase_sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn",staff_id: staff).group(:title).sum(:total_sale_price)
              @products_count = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(transaction_type: "SaleReturn").where('purchase_sale_items.product_id':product_id).where(sys_user_id: sys_user_id, 'purchase_sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn",staff_id: staff).group(:title).sum('purchase_sale_items.quantity')
              @products_sale_total = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(transaction_type: "SaleReturn").where('purchase_sale_items.product_id':product_id).where(sys_user_id: sys_user_id, 'purchase_sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn",staff_id: staff).sum(:total_sale_price)
            end
          else
            if user_name
              @products_sale_price = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(transaction_type: "SaleReturn").where('purchase_sale_items.product_id':product_id).where(sys_user_id: sys_user_id,  'purchase_sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn", user_name: user_name).group(:title).average('purchase_sale_items.sale_price')
              @products_sale = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(transaction_type: "SaleReturn").where('purchase_sale_items.product_id':product_id).where(sys_user_id: sys_user_id,  'purchase_sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn", user_name: user_name).group(:title).sum(:total_sale_price)
              @products_count = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(transaction_type: "SaleReturn").where('purchase_sale_items.product_id':product_id).where(sys_user_id: sys_user_id, 'purchase_sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn", user_name: user_name).group(:title).sum('purchase_sale_items.quantity')
              @products_sale_total = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(transaction_type: "SaleReturn").where('purchase_sale_items.product_id':product_id).where(sys_user_id: sys_user_id, 'purchase_sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn", user_name: user_name).sum(:total_sale_price)
            else
              @products_sale_price = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(transaction_type: "SaleReturn").where('purchase_sale_items.product_id':product_id).where(sys_user_id: sys_user_id,  'purchase_sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn").group(:title).average('purchase_sale_items.sale_price')
              @products_sale = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(transaction_type: "SaleReturn").where('purchase_sale_items.product_id':product_id).where(sys_user_id: sys_user_id,  'purchase_sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn").group(:title).sum(:total_sale_price)
              @products_count = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(transaction_type: "SaleReturn").where('purchase_sale_items.product_id':product_id).where(sys_user_id: sys_user_id, 'purchase_sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn").group(:title).sum('purchase_sale_items.quantity')
              @products_sale_total = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(transaction_type: "SaleReturn").where('purchase_sale_items.product_id':product_id).where(sys_user_id: sys_user_id, 'purchase_sale_items.created_at': @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn").sum(:total_sale_price)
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
        if params[:purchase_submit] == "Total Purchase PDF A4" or params[:sale_submit] == "Total Sale PDF A4"
          respond_to do |format|
            request.format = 'pdf'
            format.html
            format.pdf do
              @pos_setting=PosSetting.first
              render pdf: '['+(PurchaseSaleDetail.where(id:purchase_sale_detail_ids_from(@purchase_sale_details)).joins(:sys_user).pluck('name').uniq.join(' '))+']'+@created_at_gteq.to_s+'-'+@created_at_lteq.to_s,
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
        else
          respond_to do |format|
            request.format = 'pdf'
            format.html
            format.pdf do
              @pos_setting=PosSetting.first
              render pdf: '['+(PurchaseSaleDetail.where(id:purchase_sale_detail_ids_from(@purchase_sale_details)).joins(:sys_user).pluck('name').uniq.join(' '))+']'+@created_at_gteq.to_s+'-'+@created_at_lteq.to_s,
              layout: 'pdf.html',
              page_size: 'A8',
              margin_top: '0',
              margin_right: '0',
              margin_bottom: '0',
              margin_left: '0',
              encoding: "UTF-8",
              show_as_html: true
            end
          end
        end
      end
      if params[:submit_pdf_staff_without].present? or params[:submit_pdf_staff_without_bulk].present? or params[:email].present?
        product_id= params[:q][:purchase_sale_items_product_product_id].present? ? params[:q][:purchase_sale_items_product_product_id] : @products
        @sys_users = SysUser.all
        sys_user_id = params[:q][:sys_user_id_eq].present? ? params[:q][:sys_user_id_eq] : @sys_users
        user_name =  params[:q][:user_name_eq] if params[:q][:user_name_eq].present?
        if params[:submit_pdf_staff_without].present? or params[:email].present? or params[:submit_pdf_staff_without_bulk].present?
          if staff
            if user_name
              @products_sale_price =  PurchaseSaleItem.joins(:purchase_sale_detail,:product).where(product_id:product_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn",'purchase_sale_details.staff_id': staff, 'purchase_sale_details.user_name': user_name).group(:title).average(:sale_price)
              @products_sale =  PurchaseSaleItem.joins(:purchase_sale_detail,:product).where(product_id:product_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn",'purchase_sale_details.staff_id': staff, 'purchase_sale_details.user_name': user_name).group(:title).sum(:total_sale_price)
              @products_count = PurchaseSaleItem.joins(:purchase_sale_detail,:product).where(product_id:product_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn",'purchase_sale_details.staff_id': staff, 'purchase_sale_details.user_name': user_name).group(:title).sum('purchase_sale_items.quantity')
              @products_group = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(sys_user_id: sys_user_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn",staff_id: staff, user_name: user_name).group(:title).sum('purchase_sale_items.quantity')
              @products_group_count = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(sys_user_id: sys_user_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn",staff_id: staff, user_name: user_name).sum('purchase_sale_items.quantity')
            else
              @products_sale_price =  PurchaseSaleItem.joins(:purchase_sale_detail,:product).where(product_id:product_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn",'purchase_sale_details.staff_id': staff).group(:title).average(:sale_price)
              @products_sale =  PurchaseSaleItem.joins(:purchase_sale_detail,:product).where(product_id:product_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn",'purchase_sale_details.staff_id': staff).group(:title).sum(:total_sale_price)
              @products_count = PurchaseSaleItem.joins(:purchase_sale_detail,:product).where(product_id:product_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn",'purchase_sale_details.staff_id': staff).group(:title).sum('purchase_sale_items.quantity')
              @products_group = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(sys_user_id: sys_user_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn",staff_id: staff).group(:title).sum('purchase_sale_items.quantity')
              @products_group_count = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(sys_user_id: sys_user_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn",staff_id: staff).sum('purchase_sale_items.quantity')
            end
          else
            if user_name
              @products_sale_price =  PurchaseSaleItem.joins(:purchase_sale_detail,:product).where(product_id:product_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn", 'purchase_sale_details.user_name': user_name).group(:title).average(:sale_price)
              @products_sale =  PurchaseSaleItem.joins(:purchase_sale_detail,:product).where(product_id:product_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn", 'purchase_sale_details.user_name': user_name).group(:title).sum(:total_sale_price)
              @products_count = PurchaseSaleItem.joins(:purchase_sale_detail,:product).where(product_id:product_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn", 'purchase_sale_details.user_name': user_name).group(:title).sum('purchase_sale_items.quantity')
              @products_group = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(sys_user_id: sys_user_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn", user_name: user_name).group(:title).sum('purchase_sale_items.quantity')
              @products_group_count = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(sys_user_id: sys_user_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn", user_name: user_name).sum('purchase_sale_items.quantity')
            else
              @products_sale_price =  PurchaseSaleItem.joins(:purchase_sale_detail,:product).where(product_id:product_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn").group(:title).average(:sale_price)
              @products_sale =  PurchaseSaleItem.joins(:purchase_sale_detail,:product).where(product_id:product_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn").group(:title).sum(:total_sale_price)
              @products_count = PurchaseSaleItem.joins(:purchase_sale_detail,:product).where(product_id:product_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn").group(:title).sum('purchase_sale_items.quantity')
              @products_group = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(sys_user_id: sys_user_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn").group(:title).sum('purchase_sale_items.quantity')
              @products_group_count = PurchaseSaleDetail.joins(purchase_sale_items: :product).where(sys_user_id: sys_user_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn").sum('purchase_sale_items.quantity')
            end
          end
        else
          if staff
            if user_name
              @products_sale_price =  PurchaseSaleItem.joins(:product).where(product_id:product_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,'purchase_sale_details.staff_id': staff).group(:title).average(:cost_price)
              @products_sale =  PurchaseSaleItem.joins(:product).where(product_id:product_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,'purchase_sale_details.staff_id': staff).group(:title).sum(:total_cost_price)
              @products_sale_total =  PurchaseSaleItem.joins(:product).where(product_id:product_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,'purchase_sale_details.staff_id': staff).sum(:total_cost_price)
              @products_count = PurchaseSaleItem.joins(:product).where(product_id:product_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "Purchase",'purchase_sale_details.staff_id': staff).group(:title).sum('purchase_sale_items.quantity')
            else
              @products_sale_price =  PurchaseSaleItem.joins(:product).where(product_id:product_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,'purchase_sale_details.staff_id': staff).group(:title).average(:cost_price)
              @products_sale =  PurchaseSaleItem.joins(:product).where(product_id:product_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,'purchase_sale_details.staff_id': staff).group(:title).sum(:total_cost_price)
              @products_sale_total =  PurchaseSaleItem.joins(:product).where(product_id:product_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,'purchase_sale_details.staff_id': staff).sum(:total_cost_price)
              @products_count = PurchaseSaleItem.joins(:product).where(product_id:product_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "Purchase",'purchase_sale_details.staff_id': staff).group(:title).sum('purchase_sale_items.quantity')
            end
          else
            if user_name
              @products_sale_price =  PurchaseSaleItem.joins(:product).where(product_id:product_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day).group(:title).average(:cost_price)
              @products_sale =  PurchaseSaleItem.joins(:product).where(product_id:product_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day).group(:title).sum(:total_cost_price)
              @products_sale_total =  PurchaseSaleItem.joins(:product).where(product_id:product_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day).sum(:total_cost_price)
              @products_count = PurchaseSaleItem.joins(:product).where(product_id:product_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn").group(:title).sum('purchase_sale_items.quantity')
            else
              @products_sale_price =  PurchaseSaleItem.joins(:product).where(product_id:product_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day).group(:title).average(:cost_price)
              @products_sale =  PurchaseSaleItem.joins(:product).where(product_id:product_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day).group(:title).sum(:total_cost_price)
              @products_sale_total =  PurchaseSaleItem.joins(:product).where(product_id:product_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day).sum(:total_cost_price)
              @products_count = PurchaseSaleItem.joins(:product).where(product_id:product_id, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "SaleReturn").group(:title).sum('purchase_sale_items.quantity')
            end
          end
        end
        if params[:email].present?
          @pos_setting=PosSetting.first
          @purchase_sale_details_pdf = @q.result
          @pdf_sale=render_to_string(:pdf => "Sale Detail Full",:template => 'layouts/index_batha.pdf.erb',:filename => 'Sale Detail')
          @pdf_index=render_to_string(:pdf => "Sale Detail Short",:template => 'purchase_sale_details/index.pdf.erb',:filename => 'Totay Short Sale Detail')
        else
          if params[:submit_pdf_staff_without_bulk].present?
            respond_to do |format|
              request.format = 'pdf'
              format.html
              format.pdf do
                @pos_setting=PosSetting.first
                @purchase_sale_details_pdf = @q.result
                render pdf: '['+(PurchaseSaleDetail.where(id:purchase_sale_detail_ids_from(@purchase_sale_details_pdf)).joins(:sys_user).pluck('name').uniq.join(' '))+']'+@created_at_gteq.to_s+'-'+@created_at_lteq.to_s,
                layout: 'invoice_bulk.pdf',
                page_size: 'A4',
                margin_top: '0',
                margin_right: '0',
                margin_bottom: '0',
                margin_left: '0',
                footer:  {             # optional, use 'pdf_plain' for a pdf_plain.html.pdf.erb file, defaults to main layout
                  right: '[page] of [topage]'},
                show_as_html: (params[:debug].present? || false)
              end
            end
          else
            respond_to do |format|
              request.format = 'pdf'
              format.html
              format.pdf do
                @pos_setting=PosSetting.first
                @purchase_sale_details_pdf = @q.result
                render pdf: '['+(PurchaseSaleDetail.where(id:purchase_sale_detail_ids_from(@purchase_sale_details_pdf)).joins(:sys_user).pluck('name').uniq.join(' '))+']'+@created_at_gteq.to_s+'-'+@created_at_lteq.to_s,
                layout: 'index_batha.pdf',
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
        end

      end
      if params[:email].present?
        @pos_setting=PosSetting.first
        @purchase_sale_details_pdf = @q.result
        subject = "#{@pos_setting.display_name} - Sale Detail - From #{@created_at_gteq.to_date} To #{@created_at_lteq.to_date}"
        email = current_user.superAdmin.email_to.present? ? current_user.superAdmin.email_to : "info@munshionclick.com"
        pdf=[[@pdf_sale,'Sale_Detail'],[@pdf_index,"Sale"]]
        body=@products_sale
        ReportMailer.new_report_email(pdf,subject,email,"").deliver
        return redirect_to taxi_sale_invoices_index_path
      end
  end
  # GET /purchase_sale_details/1
  # GET /purchase_sale_details/1.json
  def show
    @pos_setting=PosSetting.first
    load_sale_other_payments_for_pdf if @purchase_sale_detail&.transaction_type == 'Sale'
    if @pos_setting.is_qr.present? && @pos_setting.website.present?
      require "rqrcode"
      qrcode = RQRCode::QRCode.new(@pos_setting.website)
      @svg = qrcode.as_svg(
          color: "000",
          shape_rendering: "crispEdges",
          module_size: 11,
          standalone: true,
          use_path: true
        )
      @str=Base64.encode64(@svg ).gsub("\n", '')
    end
    @id=PurchaseSaleDetail.where(created_at: Time.zone.now.beginning_of_day..Time.zone.now.end_of_day).count
    request.format = 'pdf'
    if params[:pdf]
      request.format = 'pdf'
      name = taxi_sale_invoice_pdf_name
      if params[:rawahel].present?
        @skip_pdf_header = true
        rawahel_nusuk_print_pdf(name)
      else
        print_pdf(name, 'pdf.html', 'A4')
      end
    elsif @pos_setting.sys_type=="FastFood"
      render :partial => "/purchase_sale_details/fast_food/create"
    else
      name = taxi_sale_invoice_pdf_name
      respond_to do |format|
        format.html
        format.pdf do
          render pdf: name,
          layout: nil,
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
  # GET /purchase_sale_details/new
  def new
    store_session_redirect_url!(request.referrer)
    @purchase_sale_details=PurchaseSaleDetail.all
    @account=current_user.user_account
    @pos_setting=PosSetting.first
    @pos_type_batha=pos_type_batha
    @departments=Department.all
    @purchase_sale_detail = PurchaseSaleDetail.new(order_id:params[:order_id],sys_user_id:params[:sys_user_id])
    if params[:duplicate].present?
      @purchase_sale_detail=PurchaseSaleDetail.find(params[:id]).dup
      @purchase_sale_detail.amount=0
    end
    if params[:order_id].present?
      order=Order.find(params[:order_id])
      unless order.purchase_sale_details.present?
        order.order_items.each do |oi|
          @purchase_sale_detail.purchase_sale_items.build(product_id: oi.product_id,item_id: oi.item_id,quantity:oi.quantity,marla: oi.marla,square_feet: oi.square_feet,cost_price:oi.cost_price,sale_price:oi.sale_price)
          @purchase_sale_detail.product_warranties.build(product_id: oi.product_id) if oi.product&.with_serial
        end
      end
    elsif params[:purchase_sale_detail_id].present? && params[:purchase_sale_type]=="SaleReturn"
      @return_purchase_sale_detail=PurchaseSaleDetail.find(params[:purchase_sale_detail_id])
      if @return_purchase_sale_detail.present?
        @purchase_sale_detail.sys_user_id = @return_purchase_sale_detail.sys_user_id
        @return_purchase_sale_detail.purchase_sale_items.each do |oi|
          @purchase_sale_detail.purchase_sale_items.build(product_id: oi.product_id,item_id: oi.item_id,quantity:oi.quantity,marla: oi.marla,square_feet: oi.square_feet,cost_price:oi.cost_price,sale_price:oi.sale_price,purchase_sale_type:'Return_type')
        end
        @return_purchase_sale_detail.product_warranties.each do |oi|
          @purchase_sale_detail.product_warranties.build(product_id: oi.product_id,serial: oi.serial)
        end
      end
    elsif params[:purchase_id].present? || params[:sale_id].present?
      p_s_id = params[:purchase_id] || params[:sale_id]
      purchase = PurchaseSaleDetail.find_by(id: p_s_id)
      purchase&.purchase_sale_items&.each do |oi|
        @purchase_sale_detail.purchase_sale_items.build(product_id: oi.product_id,item_id: oi.item_id,quantity:oi.quantity,cost_price:oi.cost_price,sale_price:oi.sale_price, size_13: oi.size_13, size_12: oi.size_12)
      end  
    else
      @purchase_sale_detail.purchase_sale_items.build
    end
    @purchase_sale_detail.contacts.build
    @purchase_sale_detail.ensure_default_hotel_detail_rows!
    @suppliers=SysUser.where(:user_group=>['Supplier','Both','Own'])
    @customers=SysUser.where(:user_group=>['Customer','Both','Salesman'])
    @items=Item.all
    @products=Product.all
    @accounts=Account.all
    @orders=Order.all
    @staffs=Staff.all
    @staffs=Staff.where(department_id: @departments.fourth.id) if @pos_type_batha
    @expense_types = ExpenseType.all
    @accounts=Account.all
    apply_transaction_date_to(@purchase_sale_detail)
  end
  # GET /purchase_sale_details/1/edit
  def edit
    store_session_redirect_url!(request.referrer)
    @account=@purchase_sale_detail.account_id
    @pos_setting=PosSetting.first
    @pos_type_batha=pos_type_batha
    @departments=Department.all
    @return_products=Product.where(id:@purchase_sale_detail.purchase_sale_items.pluck(:product_id))
    @suppliers=SysUser.where(:user_group=>['Supplier','Both','Own'])
    @items=Item.all
    @customers=SysUser.where(:user_group=>['Customer','Both','Salesman'])
    @products=Product.all
    @accounts=Account.all
    @orders=Order.all
    @expense_types = ExpenseType.all
    @staffs=Staff.all
    @staffs=Staff.where(department_id: @departments.fourth.id) if @pos_type_batha
    @purchase_sale_detail.ensure_default_hotel_detail_rows!
    if @pos_setting.sys_type=="FastFood"
      order = @purchase_sale_detail.order
      @purchase_sale_detail.purchase_sale_items.destroy_all
      order.order_items.each do |oi|
        @purchase_sale_detail.purchase_sale_items.build(product_id: oi.product_id,item_id: oi.item_id,quantity:oi.quantity,cost_price:oi.cost_price,sale_price:oi.sale_price)
        @purchase_sale_detail.product_warranties.build(product_id: oi.product_id) if oi.product&.with_serial
      end
    end
  end
  # POST /purchase_sale_details
  # POST /purchase_sale_details.json
  def create
    @pos_setting=PosSetting.first
    if @pos_setting.is_qr.present? && @pos_setting.website.present?
      require "rqrcode"
      qrcode = RQRCode::QRCode.new(@pos_setting.website)
      @svg = qrcode.as_svg(
          color: "000",
          shape_rendering: "crispEdges",
          module_size: 11,
          standalone: true,
          use_path: true
        )
      @str=Base64.encode64(@svg ).gsub("\n", '')
    end
    @sysuser=SysUser.find_by_id(purchase_sale_detail_params[:sys_user_id]).present? ? SysUser.find_by_id(purchase_sale_detail_params[:sys_user_id]) : SysUser.first
    balance=@sysuser.balance
    bill=purchase_sale_detail_params[:total_bill].to_f-purchase_sale_detail_params[:discount_price].to_f
    if @sysuser.user_group!="Supplier" && purchase_sale_detail_params[:transaction_type]=="Sale"
      fullbalance=-bill+purchase_sale_detail_params[:amount].to_f+(balance.to_f)
    else
      fullbalance=(balance.to_f+(bill.to_f))-purchase_sale_detail_params[:amount].to_f
    end
    @time = Time.zone.now
    @purchase_sale_detail = PurchaseSaleDetail.new(purchase_sale_detail_params)
    assign_taxi_trip_dates_from_products!(@purchase_sale_detail) if taxi_product_sale?
    @id=PurchaseSaleDetail.where(created_at: Time.zone.now.beginning_of_day..Time.zone.now.end_of_day).count+1
    @purchase_sale_detail.voucher_id=@id
    @purchase_sale_detail.user_name = current_user.name&.strip
    respond_to do |format|
      if @purchase_sale_detail.save!
        persist_taxi_trip_dates_from_products!(@purchase_sale_detail) if taxi_product_sale?
        sale_id_param = params[:purchase_sale_detail].try(:[], :sale_id)
        if sale_id_param.present?
          PurchaseSaleDetail.find_by(id: sale_id_param)&.update(purchase_id: @purchase_sale_detail.id)
        end
        PaymentBalanceJob.set(wait: 1.minutes).perform_later(current_user.superAdmin.company_type)
        @purchase_sale_detail.purchase_sale_items.each do |purchase|
          product=purchase.product
          if product.present? && pos_setting_sys_type == 'MobileShop'
            warranties_sale=ProductWarranty.includes(:product).joins(:purchase_sale_detail).where('purchase_sale_details.transaction_type':'Sale',product_id: product.id)
            warranties_purchase=ProductWarranty.includes(:product).joins(:purchase_sale_detail).where('purchase_sale_details.transaction_type':'Purchase',product_id: 	product.id)
            if (warranties_sale || warranties_purchase)
              sale_array=[]
              purchase_array=[]
              warranties_sale.pluck(:serial).compact.uniq.map(&:upcase).each do |purchase|
                purchase.upcase.split("\r\n").each do |purch|
                  sale_array << purch
                end
              end
              warranties_purchase.pluck(:serial).compact.uniq.map(&:upcase).each do |purchase|
                purchase.upcase.split("\r\n").each do |purch|
                  purchase_array << purch
                end
              end
              list=String.new
              (purchase_array-sale_array).select{|s| list=s+' '+list}
              product.update(warranty_list: list.gsub(' ',"\r\n")[0...-2])
            end
          end
        end
        if voucher_form_save? && @purchase_sale_detail.transaction_type=='Sale'
          if user_type(@sysuser.id)!='Supplier'
            @ledger_book = LedgerBook.new(sys_user_id: @sysuser.id,debit:(bill),credit:purchase_sale_detail_params[:amount].to_f,balance:fullbalance,comment: ledger_voucher_comment_for(@purchase_sale_detail),purchase_sale_detail_id: @purchase_sale_detail.id)
            @ledger_book.save!
          else
            @ledger_book = LedgerBook.new(sys_user_id: @sysuser.id,debit:purchase_sale_detail_params[:amount].to_f,credit:(bill),balance:fullbalance,comment: ledger_voucher_comment_for(@purchase_sale_detail),purchase_sale_detail_id: @purchase_sale_detail.id)
            @ledger_book.save!
          end
          if @purchase_sale_detail.salary_details&.first&.staff.present? || @purchase_sale_detail.staff.present?
            # @purchase_sale_detail.salary_detail_id=salary_detail.id
            @purchase_sale_detail.staff.present? ? staff=@purchase_sale_detail.staff : staff=@purchase_sale_detail.salary_details.first.staff
            staff.wage_debit += @purchase_sale_detail.carriage+@purchase_sale_detail.loading
            staff.balance += @purchase_sale_detail.carriage+@purchase_sale_detail.loading
            staff.save!
            date_time = @pos_setting.sys_type.eql?('HousingScheme') ? DateTime.now : @purchase_sale_detail.created_at
            date_time_loading = @pos_setting.sys_type.eql?('HousingScheme') ? DateTime.now+5.minutes : @purchase_sale_detail.created_at
            @purchase_sale_detail.salary_details.create(staff_id: @purchase_sale_detail.staff_id,
                                                        amount: @purchase_sale_detail.carriage, comment: "Carriage",
                                                        total_balance: staff.balance-@purchase_sale_detail.loading,
                                                        quantity: @purchase_sale_detail.purchase_sale_items_quantities, created_at: date_time,
                                                        product_id:@purchase_sale_detail&.purchase_sale_items&.first&.product_id)
                                                        
            @purchase_sale_detail.salary_details.create(staff_id: @purchase_sale_detail.staff_id, amount: @purchase_sale_detail.loading,
                                                        comment: "Loading", total_balance: staff.balance, created_at: date_time_loading,
                                                        product_id:@purchase_sale_detail&.purchase_sale_items&.first&.product_id)
          end
          if @pos_setting.sys_type=="industry" || @pos_setting.sys_type =="HousingScheme"
            if @pos_setting&.extra_settings.present? && @pos_setting&.extra_settings.try(:[], 'ghouse5').present? || @pos_setting&.extra_settings.try(:[], 'al_fatir').present? || @pos_setting&.extra_settings.try(:[], 'dynamic_installment_pdf').present?
              @pdf_template = PdfTemplate.find_by(title: 'installment', table_name: 'PurchaseSaleDetail',
                                                  method_name: 'create_show')
              request.format = 'pdf'
                format.pdf do
                  print_pdf('installment_payment', nil,'A4',false)
                end
            else
              render_voucher_create_pdf!(format) if save_with_print?
              if @pos_setting.sms_templates.present?
                send_sms(@purchase_sale_detail.sys_user&.contact&.phone_with_comma,@pos_setting.sms_templates["new_invoice"],'','') if @pos_setting.sms_templates["new_invoice"].present? && @purchase_sale_detail.amount.to_f > 0
                send_sms(@purchase_sale_detail.sys_user&.contact&.phone_with_comma,@pos_setting.sms_templates["new_fine"],'','') if @pos_setting.sms_templates["new_fine"].present? && @purchase_sale_detail.order.present? && @purchase_sale_detail.order.purchase_sale_details.count > 1 && @purchase_sale_detail.purchase_sale_items.count > 0
              end
            end
          else
            if save_with_print?
              if @pos_setting.sys_type=="FastFood"
                format.html {render :partial => "/purchase_sale_details/fast_food/create"}
              else
                render_voucher_create_pdf!(format)
              end
            end
          end
          if @pos_setting.sys_type!="FastFood"
            format.html { redirect_to session.delete(:redirect_url) || request.referer, notice: 'Sale was successfully created.' }
          else
            format.html { redirect_to session.delete(:redirect_url) || request.referer, notice: 'Sale was successfully created.' }
          end
        else
          @purchase_sale_detail.purchase_sale_items.each do |purchase|
            product=purchase.product
            if product.present? && pos_setting_sys_type == 'MobileShop'
              warranties_sale=ProductWarranty.includes(:product).joins(:purchase_sale_detail).where('purchase_sale_details.transaction_type':'Sale',product_id: product.id)
              warranties_purchase=ProductWarranty.includes(:product).joins(:purchase_sale_detail).where('purchase_sale_details.transaction_type':'Purchase',product_id: 	product.id)
              if warranties_sale || warranties_purchase
                sale_array=[]
                purchase_array=[]
                warranties_sale.pluck(:serial).compact.uniq.map(&:upcase).each do |purchase|
                  purchase.upcase.split("\r\n").each do |purch|
                    sale_array << purch
                  end
                end
                warranties_purchase.pluck(:serial).compact.uniq.map(&:upcase).each do |purchase|
                  purchase.upcase.split("\r\n").each do |purch|
                    purchase_array << purch
                  end
                end
                list=String.new
                (purchase_array-sale_array).select{|s| list=s+' '+list}
                product.update(warranty_list: list.gsub(' ',"\r\n")[0...-2])
              end
            end
          end
          @ledger_book = LedgerBook.new(sys_user_id: @sysuser.id,debit:purchase_sale_detail_params[:amount].to_f,credit:(bill),balance:fullbalance,comment: ledger_voucher_comment_for(@purchase_sale_detail),purchase_sale_detail_id: @purchase_sale_detail.id,account_id: @purchase_sale_detail.account_id)
          @ledger_book.save!
          render_voucher_create_pdf!(format) if save_with_print?
          format.html { redirect_to taxi_purchase_sale_details_path, notice: 'Purchase was successfully created.' }
        end
        format.json { render :show, status: :created, location: @purchase_sale_detail }
      else
        @pos_type_batha=pos_type_batha
        @departments=Department.all
        @suppliers=SysUser.where(:user_group=>['Supplier','Both','Own'])
        @customers=SysUser.where(:user_group=>['Customer','Both','Salesman'])
        @items=Item.all
        @products=Product.all
        @accounts=Account.all
        @orders=Order.all
        @staffs=Staff.where(department_id: @departments.fourth.id) if @pos_type_batha
        @staffs=Staff.all if pos_setting_sys_type=="HousingScheme"
        @expense_types = ExpenseType.all
        @accounts=Account.all
        format.html { render :new }
        format.json { render json: @purchase_sale_detail.errors, status: :unprocessable_entity }
      end
    end
  end

  # PATCH/PUT /purchase_sale_details/1
  # PATCH/PUT /purchase_sale_details/1.json
  def update
    @pos_setting=PosSetting.first
    respond_to do |format|
      purchase=Hash.new
      @purchase_sale_detail.purchase_sale_items.each do |item|
        purchase[item.product_id]=item.quantity if item.product_id.present?
      end
      before_update_carriage_loading = @purchase_sale_detail.carriage+@purchase_sale_detail.loading
      @before_products_cost=@purchase_sale_detail.purchase_sale_items.group(:product_id).sum(:cost_price)
      @before_products_quantity=@purchase_sale_detail.purchase_sale_items.group(:product_id).sum('purchase_sale_items.quantity')
      @before_products_count=@purchase_sale_detail.purchase_sale_items.group(:product_id).count
      product_list = Product.where(id: @purchase_sale_detail.purchase_sale_items.pluck(:product_id))
      if taxi_product_sale?
        @purchase_sale_detail.assign_attributes(purchase_sale_detail_params)
        assign_taxi_trip_dates_from_products!(@purchase_sale_detail)
        updated = @purchase_sale_detail.save!
        persist_taxi_trip_dates_from_products!(@purchase_sale_detail) if updated
      else
        updated = @purchase_sale_detail.update!(purchase_sale_detail_params)
      end
      if updated
        if @purchase_sale_detail.transaction_type=='Sale'
          product_list.each do |product|
            if product.present? && pos_setting_sys_type == 'MobileShop'
              warranties_sale=ProductWarranty.includes(:product).joins(:purchase_sale_detail).where('purchase_sale_details.transaction_type':'Sale',product_id: product.id)
              warranties_purchase=ProductWarranty.includes(:product).joins(:purchase_sale_detail).where('purchase_sale_details.transaction_type':'Purchase',product_id: 	product.id)
              if warranties_sale || warranties_purchase
                sale_array=[]
                purchase_array=[]
                warranties_sale.pluck(:serial).compact.uniq.map(&:upcase).each do |purchase|
                  purchase.upcase.split("\r\n").each do |purch|
                    sale_array << purch
                  end
                end
                warranties_purchase.pluck(:serial).compact.uniq.map(&:upcase).each do |purchase|
                  purchase.upcase.split("\r\n").each do |purch|
                    purchase_array << purch
                  end
                end
                list=String.new
                (purchase_array-sale_array).select{|s| list=s+' '+list}
                product.update(warranty_list: list.gsub(' ',"\r\n")[0...-2])
              end
            end
          end

          @purchase_sale_detail.purchase_sale_items.update_all('total_cost_price=cost_price*quantity')
          products=@purchase_sale_detail.purchase_sale_items.pluck(:product_id,'purchase_sale_items.quantity',:cost_price)
          products.each do |product|
            if purchase[product.first].present?
              product_quantity = purchase[product.first].to_f-product.second.to_f
              productstock = Product.find(product.first)
              if @before_products_quantity[product.first]>product.second.to_f
                cost_price=((productstock.cost.to_f*(([productstock.stock, 0].max).to_f))+(product.last.to_f*(@before_products_quantity[product.first]-product.second.to_f)))/([productstock.stock, 0].max.to_f+(@before_products_quantity[product.first]-product.second.to_f))
                productstock.update!(stock: productstock.stock+product_quantity,cost:cost_price)
              elsif @before_products_quantity[product.first]<product.second.to_f
                purchase_sale_item=@purchase_sale_detail.purchase_sale_items.where(product_id:product.first)
                purchase_sale_item.each do |p|
                  p.update(cost_price:((productstock.cost.to_f*@before_products_quantity[product.first].to_f)+((product.second.to_f-@before_products_quantity[product.first].to_f)*p.cost_price.to_f))/(product.second.to_f))
                  p.update(total_cost_price:(p.reload.cost_price.to_f*p.reload.quantity.to_f))
                end
                productstock.update!(stock: productstock.stock+product_quantity)
              end
            end
          end
          if @purchase_sale_detail.salary_details.present?
            if @purchase_sale_detail.salary_details&.first&.staff.present?
              staff = @purchase_sale_detail.salary_details.first.staff if @purchase_sale_detail.salary_details.first.staff.present?
              
              carriage_salary = @purchase_sale_detail.salary_details.find_by(comment: 'Carriage')
              carriage_salary.staff = @purchase_sale_detail.staff if staff != @purchase_sale_detail.staff
              carriage_salary.product_id = @purchase_sale_detail&.purchase_sale_items&.first&.product_id
              carriage_salary.save!

              staff.wage_debit = ((@purchase_sale_detail.carriage+@purchase_sale_detail.loading)-before_update_carriage_loading+staff.wage_debit)
              staff.balance = ((@purchase_sale_detail.carriage+@purchase_sale_detail.loading)-before_update_carriage_loading+staff.balance)
              staff.save!
              date_time = @pos_setting.sys_type.eql?('HousingScheme') ? DateTime.now : @purchase_sale_detail.created_at
              date_time_loading = @pos_setting.sys_type.eql?('HousingScheme') ? DateTime.now+5.minutes : @purchase_sale_detail.created_at
              comment = 'Rebate Unit: '+@purchase_sale_detail&.purchase_sale_items_names_and_quantity&.first&.first.to_s+ ' X ' + @purchase_sale_detail&.purchase_sale_items_names_and_quantity&.first[11].to_s + '-M ' + @purchase_sale_detail&.purchase_sale_items_names_and_quantity&.first[12].to_s+'-sqr'
              carriage_salary.staff_ledger_book.update(comment: comment)
              

              if carriage_salary.amount.present? || carriage_salary.staff.present?
                carriage_salary.update(
                  amount: @purchase_sale_detail.carriage,
                  total_balance: staff.balance - @purchase_sale_detail.loading,
                  quantity: @purchase_sale_detail.purchase_sale_items_quantities,
                )
              else
                carriage_salary.update(
                  amount: @purchase_sale_detail.carriage,
                  total_balance: staff.balance - @purchase_sale_detail.loading,
                  quantity: @purchase_sale_detail.purchase_sale_items_quantities,
                  created_at: date_time
                )
              end
              loading_salary = @purchase_sale_detail.salary_details.find_by(
                comment: 'Loading'
              )
              comment = 'Own/Resale Unit: '+@purchase_sale_detail&.purchase_sale_items_names_and_quantity&.first&.first.to_s+ ' X ' + @purchase_sale_detail&.purchase_sale_items_names_and_quantity&.first[11].to_s + '-M ' + @purchase_sale_detail&.purchase_sale_items_names_and_quantity&.first[12].to_s+'-sqr'
              loading_salary.staff_ledger_book.update(comment:comment)
              loading_salary.staff = @purchase_sale_detail.staff if staff != @purchase_sale_detail.staff
              loading_salary.product_id = @purchase_sale_detail&.purchase_sale_items&.first&.product_id
              loading_salary.save!

              if loading_salary.amount.present? || carriage_salary.staff.present?
                loading_salary.update(
                  amount: @purchase_sale_detail.loading,
                  total_balance: staff.balance,
                  created_at: date_time_loading
                )
              else
                loading_salary.update(
                  amount: @purchase_sale_detail.loading,
                  total_balance: staff.balance,
                )
              end
            end
          else
            if @purchase_sale_detail.staff.present?
              staff=@purchase_sale_detail.staff
              date_time = @pos_setting.sys_type.eql?('HousingScheme') ? DateTime.now : @purchase_sale_detail.created_at
              date_time_loading = @pos_setting.sys_type.eql?('HousingScheme') ? DateTime.now+5.minutes : @purchase_sale_detail.created_at
              staff.wage_debit = ((@purchase_sale_detail.carriage+@purchase_sale_detail.loading)-before_update_carriage_loading+staff.wage_debit)
              staff.balance = ((@purchase_sale_detail.carriage+@purchase_sale_detail.loading)-before_update_carriage_loading+staff.balance)
              staff.save!
              @purchase_sale_detail.salary_details.build(staff_id: @purchase_sale_detail.staff_id, amount: @purchase_sale_detail.carriage, comment: "Carriage", total_balance: staff.balance-@purchase_sale_detail.loading,quantity: @purchase_sale_detail.purchase_sale_items_quantities, created_at: date_time)
              @purchase_sale_detail.salary_details.build(staff_id: @purchase_sale_detail.staff_id, amount: @purchase_sale_detail.loading, comment: "Loading", total_balance: staff.balance,created_at: date_time_loading)
            end
          end
          @purchase_sale_detail.save!
          if @pos_setting.sms_templates.present?
            send_sms(@purchase_sale_detail.sys_user&.contact&.phone_with_comma,@pos_setting.sms_templates["update_invoice"],'','') if @pos_setting.sms_templates["update_invoice"].present? && @purchase_sale_detail.amount.to_f > 0
            send_sms(@purchase_sale_detail.sys_user&.contact&.phone_with_comma,@pos_setting.sms_templates["update_fine"],'','') if @pos_setting.sms_templates["update_fine"].present? && @purchase_sale_detail.order.present? && @purchase_sale_detail.order.purchase_sale_details.count > 1 && @purchase_sale_detail.purchase_sale_items.count > 0
          end

          UserLedgerBookJob.perform_later(current_user.superAdmin.company_type,@purchase_sale_detail.sys_user_id)
          AccountPaymentJob.perform_later(current_user.superAdmin.company_type,@purchase_sale_detail.account_id)
          SalaryDetailJob.perform_later(current_user.superAdmin.company_type,@purchase_sale_detail.staff_id)

          if save_with_print?
            render_voucher_create_pdf!(format)
          else
            format.html { redirect_to session.delete(:redirect_url) || request.referer, notice: 'Sale detail was successfully updated.' }
          end
        else
          @purchase_sale_detail.purchase_sale_items.each do |purchase|
            product=purchase.product
            if product.present? && pos_setting_sys_type == 'MobileShop'
              warranties_sale=ProductWarranty.includes(:product).joins(:purchase_sale_detail).where('purchase_sale_details.transaction_type':'Sale',product_id: product.id)
              warranties_purchase=ProductWarranty.includes(:product).joins(:purchase_sale_detail).where('purchase_sale_details.transaction_type':'Purchase',product_id: 	product.id)
              if warranties_sale || warranties_purchase
                sale_array=[]
                purchase_array=[]
                warranties_sale.pluck(:serial).compact.uniq.map(&:upcase).each do |purchase|
                  purchase.upcase.split("\r\n").each do |purch|
                    sale_array << purch
                  end
                end
                warranties_purchase.pluck(:serial).compact.uniq.map(&:upcase).each do |purchase|
                  purchase.upcase.split("\r\n").each do |purch|
                    purchase_array << purch
                  end
                end
                list=String.new
                (purchase_array-sale_array).select{|s| list=s+' '+list}
                product.update(warranty_list: list.gsub(' ',"\r\n")[0...-2])
              end
            end
          end
          products=@purchase_sale_detail.purchase_sale_items.pluck(:product_id,'purchase_sale_items.quantity',:cost_price)
          products.each do |product|
            if purchase[product.first].present?
              product_quantity = product.second.to_f-purchase[product.first].to_f
              productstock = Product.find(product.first)
              cost_price=(((productstock.cost.to_f)*(([productstock.stock.to_f, 0].max).to_f))-((@before_products_cost[product.first].to_f/@before_products_count[product.first].to_f)*@before_products_quantity[product.first].to_f)+(product.last.to_f*product.second.to_f))/([productstock.stock.to_f, 0].max.to_f+product.second.to_f-@before_products_quantity[product.first].to_f)
              if cost_price.present? && !cost_price.nan? && !(cost_price == Float::INFINITY || cost_price == -Float::INFINITY)
                productstock.update!(stock: productstock.stock.to_f+product_quantity,cost: cost_price.to_f)
              else
                productstock.update!(stock: productstock.stock.to_f+product_quantity)
              end
            end
          end
          
          UserLedgerBookJob.perform_later(current_user.superAdmin.company_type,@purchase_sale_detail.sys_user_id)
          AccountPaymentJob.perform_later(current_user.superAdmin.company_type,@purchase_sale_detail.account_id)
          SalaryDetailJob.perform_later(current_user.superAdmin.company_type,@purchase_sale_detail.staff_id)

          if save_with_print?
            render_voucher_create_pdf!(format)
          else
            format.html { redirect_to taxi_purchase_sale_details_path, notice: 'Purchase detail was successfully updated.' }
          end
        end
        format.json { render :show, status: :ok, location: @purchase_sale_detail }
      else
        @departments=Department.all
        @suppliers=SysUser.where(:user_group=>['Supplier','Both','Own'])
        @customers=SysUser.where(:user_group=>['Customer','Both','Salesman'])
        @items=Item.all
        @products=Product.all
        @accounts=Account.all
        @orders=Order.all
        @staffs=Staff.where(department_id: @departments.fourth.id) if pos_setting_sys_type=="batha" or pos_setting_sys_type=="Factory"
        @staffs=Staff.all if pos_setting_sys_type=="HousingScheme"
        @expense_types = ExpenseType.all
        @accounts=Account.all
        format.html { render :edit }
        format.json { render json: @purchase_sale_detail.errors, status: :unprocessable_entity }
      end
    end
  end
  # DELETE /purchase_sale_details/1
  # DELETE /purchase_sale_details/1.json
  def destroy
    type=@purchase_sale_detail.transaction_type
    @products=Product.where(id:@purchase_sale_detail.purchase_sale_items.pluck(:product_id))
    # @purchase_sale_detail.purchase_sale_items.destroy_all if @purchase_sale_detail.purchase_sale_items.present?
    # @purchase_sale_detail.ledger_book.destroy if @purchase_sale_detail.ledger_book.present?
    # @purchase_sale_detail.salary_details.destroy if @purchase_sale_detail.salary_details.present?
    @purchase_sale_detail.destroy
    ledger_book = @purchase_sale_detail.sys_user.ledger_books.last
    UserLedgerBookJob.perform_later(current_user.superAdmin.company_type,@purchase_sale_detail.sys_user_id)
    AccountPaymentJob.perform_later(current_user.superAdmin.company_type,@purchase_sale_detail.account_id)
    SalaryDetailJob.perform_later(current_user.superAdmin.company_type,@purchase_sale_detail.staff_id)
    @products.each do |product|
      if product.present?
        warranties_sale=ProductWarranty.includes(:product).joins(:purchase_sale_detail).where('purchase_sale_details.transaction_type':'Sale',product_id: product.id)
        warranties_purchase=ProductWarranty.includes(:product).joins(:purchase_sale_detail).where('purchase_sale_details.transaction_type':'Purchase',product_id: 	product.id)
        if warranties_sale || warranties_purchase
          sale_array=[]
          purchase_array=[]
          warranties_sale.pluck(:serial).compact.uniq.map(&:upcase).each do |purchase|
            purchase.upcase.split("\r\n").each do |purch|
              sale_array << purch
            end
          end
          warranties_purchase.pluck(:serial).compact.uniq.map(&:upcase).each do |purchase|
            purchase.upcase.split("\r\n").each do |purch|
              purchase_array << purch
            end
          end
          list=String.new
          (purchase_array-sale_array).select{|s| list=s+' '+list}
          product.update(warranty_list: list.gsub(' ',"\r\n")[0...-2])
        end
      end
    end

    if type=="Purchase"
      respond_to do |format|
        format.html { redirect_to taxi_purchase_sale_details_path, notice: 'Purchase sale detail was successfully destroyed.' }
        format.json { head :no_content }
        format.js   { render :layout => false }
      end
    else
      respond_to do |format|
        format.html { redirect_to taxi_sale_invoices_index_path, notice: 'Purchase sale detail was successfully destroyed.' }
        format.json { head :no_content }
        # format.js   { render :layout => false }
      end
    end
  end

  def return
    @created_at_gteq = DateTime.now
    @created_at_lteq = DateTime.now
    @item_types = ItemType.all
    @sys_users = SysUser.all
    @products=Product.all
    if params[:q].present?
      # @department = params[:q][:department_id]
      @created_at_gteq = params[:q][:created_at_gteq] if params[:q][:created_at_gteq].present?
      @created_at_lteq = params[:q][:created_at_lteq] if params[:q][:created_at_lteq].present?
      params[:q][:created_at_lteq] = params[:q][:created_at_lteq].to_date.end_of_day if params[:q][:created_at_lteq].present?
      @title = params[:q][:sys_user_id_eq]
      @code = params[:q][:credit_eq]
      @q = PurchaseSaleDetail.includes(:purchase_sale_items).joins(:purchase_sale_items).ransack(params[:q])
    else
      @q = PurchaseSaleDetail.includes(:purchase_sale_items).joins(:purchase_sale_items).ransack(params[:q])
    end
    @product_warranties_list = ProductWarranty.all
    @list_warranties=[]
    @product_warranties_list.pluck(:serial).uniq.each do |purchase|
      if purchase.present?
        purchase.split("\r\n").each do |purch|
          @list_warranties << purch
        end
      end
    end

    if @q.result.count > 0
      @q.sorts = 'id desc' if @q.sorts.empty?
    end
    @purchase_sale_details = @q.result.page(params[:page]).per(25)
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
      @q = PurchaseSaleDetail.joins(:sys_user, purchase_sale_items: :product)
                              .includes(:sys_user, purchase_sale_items: :product)
                              .where(transaction_type: params[:transaction_type])
                              .ransack(params[:q])
    else
      @q = PurchaseSaleDetail.joins(:sys_user, purchase_sale_items: :product)
                              .includes(:sys_user, purchase_sale_items: :product)
                              .where(created_at: date_limit, transaction_type: params[:transaction_type])
                              .ransack(params[:q])
    end
    @total_purchase_customer = @q.result.group('sys_users.name').sum(:total_bill)
    @total_paid_customer = @q.result.group('sys_users.name').sum(:amount)
    @total_purchase_products = @q.result.group('products.title').sum('purchase_sale_items.quantity')
    @total_purchase_customer_date = @q.result.group("date(purchase_sale_details.created_at)").sum(:total_bill)
    @total_paid_customer_date = @q.result.group("date(purchase_sale_details.created_at)").sum(:amount)
    @total_purchase_product_date = @q.result.group("date(purchase_sale_details.created_at)").sum('purchase_sale_items.quantity')

    respond_to do |format|
      format.js
    end

  end

  def pdf_download_for_psd
    respond_to do |format|
      format.js
    end
  end

  def csv_file_of_sale_day
    require 'csv'

    tour_from = params.dig(:q, :purchase_sale_items_expiry_date_gteq).presence
    tour_to = params.dig(:q, :purchase_sale_items_expiry_date_lteq).presence
    ride_level_csv =
      tour_from.present? || tour_to.present? || taxi_sale_index_line_by_ride?
    if ride_level_csv
      send_data csv_sale_day_by_tour_date(tour_from, tour_to),
                filename: "sale-invoices-tour-#{Date.today}.csv",
                disposition: :attachment
      return
    end

    headers = [
      'Sr#', 'Date', "Customer's Name", 'Phone number', 'No. of Trips',
      'Invoice #', 'Vehicle', 'Amount in Pkr', 'Amount in SAR', 'Paid / Unpaid'
    ]

    sar_to_pkr_rate = fetch_sar_to_pkr_rate
    psd_ids = @purchase_sale_detail_k || @k.result.distinct.pluck('purchase_sale_details.id')
    records = taxi_sale_index_ordered_records(psd_ids, includes: :purchase_sale_items)
    populate_sale_other_payment_index_vars!(psd_ids, psd_ids)

    total_sar = 0.0
    total_pkr = 0.0
    rows = records.each_with_index.map do |psd, index|
      sar = psd.total_bill.to_f.round(2)
      pkr = sar_to_pkr_rate ? (sar * sar_to_pkr_rate).round(2) : nil
      total_sar += sar
      total_pkr += pkr if pkr
      sale_other = (@sale_other_payment_credit_sum_by_psd_id || {})[psd.id].to_f
      remaining = (psd.total_bill.to_f - psd.discount_price.to_f - psd.amount.to_f - sale_other).round(2)
      status = remaining.positive? ? 'Unpaid' : 'Paid'
      vehicles = psd.purchase_sale_items.map(&:size_13).reject(&:blank?).uniq.join(' + ')

      [
        index + 1,
        psd.created_at&.strftime('%-d-%b-%y'),
        psd.l_c,
        psd.job_no,
        psd.purchase_sale_items.size,
        "#{psd.voucher_id}##{psd.id}",
        vehicles,
        pkr,
        sar,
        status
      ]
    end

    from_label = @created_at_gteq.respond_to?(:to_date) ? @created_at_gteq.to_date.strftime('%d %B %Y') : @created_at_gteq
    to_label = @created_at_lteq.respond_to?(:to_date) ? @created_at_lteq.to_date.strftime('%d %B %Y') : @created_at_lteq

    csv_data = CSV.generate(headers: true) do |csv|
      csv << ["From #{from_label} to #{to_label}"]
      csv << ["SAR to PKR rate: #{sar_to_pkr_rate || '—'}"]
      csv << headers
      rows.each { |row| csv << row }
      csv << ['', '', '', '', '', '', 'Total', (sar_to_pkr_rate ? total_pkr.round(2) : ''), total_sar.round(2), '']
      csv << ["Report by: #{current_user.name}"]
    end

    filename = "sale-invoices-#{Date.today}.csv"
    send_data csv_data, filename: filename, disposition: :attachment
  end

  # Tour-date CSV: one row per route (matches shared CVS Format.xlsx layout).
  def csv_sale_day_by_tour_date(tour_from, tour_to)
    psd_ids = @purchase_sale_detail_k || @k.result.distinct.pluck('purchase_sale_details.id')
    line_items = taxi_sale_sorted_ride_rows(
      psd_ids,
      tour_from: tour_from,
      tour_to: tour_to,
      includes_product: true
    )

    daily_sr_by_date = Hash.new(0)
    total_sar = 0.0

    headers = [
      'Date', 'Day', 'Daily SR#', 'Invoice No#', 'Booking Reference', 'Customer Name',
      'Customer Contact', 'Route', 'Time', 'Vehicle', 'Total Price (SAR)'
    ]

    rows = line_items.map do |psd, item|
      tour_on = item.expiry_date.in_time_zone.to_date
      daily_sr_by_date[tour_on] += 1
      sar = item.total_sale_price.to_f.round(2)
      total_sar += sar

      [
        tour_on.strftime('%-d-%b-%y'),
        item.expiry_date.in_time_zone.strftime('%a'),
        daily_sr_by_date[tour_on],
        psd.id,
        psd.reference_no,
        psd.l_c,
        psd.job_no,
        item.product&.title,
        item.expiry_date.in_time_zone.strftime('%I:%M %p'),
        item.size_13,
        sar
      ]
    end

    CSV.generate(headers: true) do |csv|
      csv << headers
      rows.each { |row| csv << row }
      csv << ['', '', '', '', '', '', '', '', '', 'Total', total_sar.round(2)]
    end
  end

  def change_background_color
    item = PurchaseSaleItem.find_by(id: params[:id])
    item&.update(size_9: 'true')
    render json: { success: item.present?, id: item&.id }
  end

  def assign_taxi_route_driver
    item = PurchaseSaleItem
           .joins(:purchase_sale_detail)
           .merge(PurchaseSaleDetail.where(transaction_type: :Sale))
           .find_by(id: params[:id])
    staff = Staff.driver_active_staff.find_by(id: params[:staff_id])
    amount = params[:driver_pay_amount].to_s.strip

    if item.blank? || staff.blank? || amount.blank?
      return render json: { success: false, error: 'Driver and amount are required.' },
                    status: :unprocessable_entity
    end

    pay = amount.to_f
    if pay.negative?
      return render json: { success: false, error: 'Amount cannot be negative.' },
                    status: :unprocessable_entity
    end

    bill = item.total_sale_price.to_f
    attrs = {
      DRIVER_NAME_ATTR => staff.name.to_s,
      DRIVER_PHONE_ATTR => staff.phone.to_s,
      DRIVER_PAY_ATTR => pay.round(2).to_s,
      DRIVER_STAFF_ID_ATTR => staff.id.to_s
    }
    unless item.update(attrs)
      return render json: { success: false, error: item.errors.full_messages.to_sentence },
                    status: :unprocessable_entity
    end

    remaining = (bill - pay).round(2)
    render json: {
      success: true,
      id: item.id,
      driver_name: staff.name,
      driver_phone: staff.phone,
      driver_pay: pay.round(2),
      total_bill: bill.round(2),
      remaining: remaining
    }
  end

  def update_taxi_route_payment_status
    item = PurchaseSaleItem
           .joins(:purchase_sale_detail)
           .merge(PurchaseSaleDetail.where(transaction_type: :Sale))
           .find_by(id: params[:id])
    status = params[:payment_status].to_s.strip

    if item.blank?
      return render json: { success: false, error: 'Route not found.' }, status: :not_found
    end

    if status.present? && !PAYMENT_STATUSES.include?(status)
      return render json: { success: false, error: 'Invalid payment status.' },
                    status: :unprocessable_entity
    end

    attrs = if status.blank?
              { PAYMENT_STATUS_ATTR => '0' }
            else
              row = { PAYMENT_STATUS_ATTR => status }
              payment_type = status.start_with?('Cash') ? 'Cash' : (status.start_with?('Voucher') ? 'Voucher' : nil)
              row[PAYMENT_TYPE_ATTR] = payment_type if payment_type
              row
            end

    unless item.update(attrs)
      return render json: { success: false, error: item.errors.full_messages.to_sentence },
                    status: :unprocessable_entity
    end

    render json: { success: true, id: item.id, payment_status: status.presence }
  end

  # POST /purchase_sale_details/export_stash
  # Holds Ransack filters + Company Bill ids server-side; PDF opens via short GET.
  def stash_index_export
    token = SecureRandom.urlsafe_base64(16)
    payload = {
      'q' => params[:q].present? ? params[:q].to_unsafe_h : {},
      'sale' => params[:sale],
      'return' => params[:return],
      'sar_to_pkr_rate' => params[:sar_to_pkr_rate],
      'previous_balance_sar' => params[:previous_balance_sar],
      'purchase_sale_detail_ids' => Array(params[:purchase_sale_detail_ids]).map(&:to_s)
    }
    write_export_stash_file(token, payload)

    url_params = { export_token: token }
    url_params[:sale] = params[:sale] if params[:sale].present?
    url_params[:return] = params[:return] if params[:return]
    url_params[:sale_submit] = params[:sale_submit] if params[:sale_submit].present?
    url_params[:purchase_submit] = params[:purchase_submit] if params[:purchase_submit].present?
    url_params[:csv] = params[:csv] if params[:csv].present?

    render json: { url: flattened_purchase_sale_details_path(url_params) }
  end

  private

    def voucher_form_save?
      %w[save save\ with\ print].include?(params[:commit].to_s.downcase)
    end

    def save_with_print?
      params[:commit].to_s.downcase == 'save with print'
    end

    def render_voucher_create_pdf!(format)
      request.format = 'pdf'
      format.pdf do
        name = "#{@purchase_sale_detail.sys_user&.name} Invoice ##{@purchase_sale_detail.id}"
        if current_user.company_type == 'bcfm'
          print_pdf(name, 'pdf_bcfm.html', 'A4', true)
        else
          print_pdf(name, 'pdf.html', 'A4', true)
        end
      end
    end

    def ledger_voucher_comment_for(purchase_sale_detail)
      day = purchase_sale_detail_params["created_at(3i)"]
      month = purchase_sale_detail_params["created_at(2i)"]
      year = purchase_sale_detail_params["created_at(1i)"]
      date_str =
        if day.present? && month.present? && year.present?
          "#{day}/#{month}/#{year}"
        else
          created = purchase_sale_detail.created_at.presence || @time
          "#{created.day}/#{created.month}/#{created.year}"
        end
      "Voucher ##{purchase_sale_detail.id}  ||  #{date_str} #{@time.strftime('at %I:%M%p')}"
    end

    def merge_stashed_export_params!
      token = params[:export_token].to_s
      return if token.blank? || current_user.blank?

      payload = read_export_stash_file(token)
      return unless payload
      stash = payload.with_indifferent_access

      params[:q] = stash[:q].presence || {}
      params[:sale] ||= stash[:sale] if stash[:sale].present?
      params[:return] ||= stash[:return] if stash[:return].present?
      params[:sar_to_pkr_rate] ||= stash[:sar_to_pkr_rate] if stash[:sar_to_pkr_rate].present?
      params[:previous_balance_sar] ||= stash[:previous_balance_sar] if stash.key?(:previous_balance_sar)
      if stash[:purchase_sale_detail_ids].present?
        params[:purchase_sale_detail_ids] = stash[:purchase_sale_detail_ids]
      end
    end

    def export_stash_dir
      Rails.root.join('storage', 'psd_export_stash')
    end

    def export_stash_file(token)
      export_stash_dir.join("#{current_user.id}_#{token}.json")
    end

    def write_export_stash_file(token, payload)
      FileUtils.mkdir_p(export_stash_dir)
      atomic_write = payload.merge('stashed_at' => Time.current.to_i).to_json
      path = export_stash_file(token)
      File.write(path, atomic_write)
      path
    end

    def read_export_stash_file(token)
      path = export_stash_file(token)
      return nil unless File.file?(path)

      data = JSON.parse(File.read(path))
      FileUtils.rm_f(path)
      return nil if data['stashed_at'].to_i < 10.minutes.ago.to_i

      data.except('stashed_at')
    rescue JSON::ParserError, Errno::ENOENT
      nil
    end

    # Company Bill only: row checkboxes may narrow the export; never used for Quantity details PDF.
    def company_bill_psd_ids(allowed_ids)
      Array(params[:purchase_sale_detail_ids]).map(&:to_i) & Array(allowed_ids)
    end

    def sale_list_pdf_download_name(records)
      party = PurchaseSaleDetail.where(id: purchase_sale_detail_ids_from(records)).joins(:sys_user).pluck('name').uniq.join(' ')
      "[#{party}]#{@created_at_gteq}-#{@created_at_lteq}"
    end

    # Shorter wkhtmltopdf title than listing every company name (avoids huge HTML metadata).
    def company_bill_pdf_download_name(records)
      names = records.map { |r| r.sys_user&.name }.compact.map(&:squish).uniq
      party =
        if names.empty?
          nil
        elsif names.one?
          names.first
        else
          shown = names.first(3).join(', ')
          names.size > 3 ? "#{shown} +#{names.size - 3} more" : shown
        end
      ['Company Bill', party].compact.join(' ')
    end

    # wicked_pdf reads margin: { top, bottom, left, right } (mm), not margin_top keys.
    def wicked_pdf_margins_from_pos_setting(pos_setting)
      {
        margin: {
          top: pos_setting&.pdf_margin_top.to_f,
          bottom: pos_setting&.pdf_margin_bottom.to_f,
          left: pos_setting&.pdf_margin_left.to_f,
          right: pos_setting&.pdf_margin_right.to_f
        }
      }
    end

    def assign_psd_index_totals!(psd_ids)
      scope = PurchaseSaleDetail.where(id: psd_ids)
      @total_bil = scope.sum(:total_bill)
      @total_am = scope.sum(:amount)
      @total_dis = scope.sum(:discount_price)
      @total_profit = PurchaseSaleItem.where(purchase_sale_detail_id: psd_ids)
        .sum('total_sale_price - total_cost_price')
    end

    # Only uses manual params[:sar_to_pkr_rate]; no API / default fallback.
    def fetch_sar_to_pkr_rate
      manual = params[:sar_to_pkr_rate].presence&.to_f
      return manual.round(3) if manual.present? && manual.positive?

      nil
    end

    def fetch_previous_balance_sar
      raw = params[:previous_balance_sar].to_s.strip.gsub(',', '')
      return nil if raw.blank?

      val = raw.to_f
      return nil if val.negative?

      val.round(2)
    end

    # Default: voucher # (id) large to small. Alert and tour-date filters use
    # earliest pickup on each voucher. Explicit q[s] uses the chosen column.
    def taxi_sale_index_ordered_psd_ids(psd_ids)
      return [] if psd_ids.blank?

      if taxi_sale_index_sort_by_tour_time?
        PurchaseSaleItem
          .where(purchase_sale_detail_id: psd_ids)
          .group(:purchase_sale_detail_id)
          .order(Arel.sql('MIN(expiry_date) IS NULL, MIN(expiry_date) ASC'))
          .pluck(:purchase_sale_detail_id)
      else
        relation = PurchaseSaleDetail.where(id: psd_ids)
        sorts = @k&.sorts
        if sorts.present?
          sorts.each { |sort| relation = relation.order(sort.name => sort.dir) }
          relation = relation.order(id: :desc) unless sorts.any? { |s| s.name.to_s == 'id' }
        else
          relation = relation.order(id: :desc)
        end
        relation.pluck(:id)
      end
    end

    def taxi_sale_index_sort_by_tour_time?
      return true if params[:alert].present?

      q = params[:q]
      if q.present?
        q = q.to_unsafe_h if q.respond_to?(:to_unsafe_h)
        return true if q[:purchase_sale_items_expiry_date_gteq].present? ||
          q[:purchase_sale_items_expiry_date_lteq].present?
      end

      false
    end

    # One row per invoice on the sale book; per-route rows only for pickup alerts
    # or tour-date filters (operations views). Rider details PDF still uses
    # taxi_sale_sorted_ride_rows.
    def taxi_sale_index_line_by_ride?
      return false unless params[:sale].present?

      params[:alert].present? ||
        params.dig(:q, :purchase_sale_items_expiry_date_gteq).present? ||
        params.dig(:q, :purchase_sale_items_expiry_date_lteq).present?
    end

    # Same pickup-time order as the sale index (by ride) and Rider details PDF.
    def taxi_sale_sorted_ride_rows(psd_ids, tour_from:, tour_to:, includes_product: false)
      return [] if psd_ids.blank?

      tour_filtered = tour_from.present? || tour_to.present?
      tour_from_time = tour_from.present? ? tour_from.to_time : nil
      tour_to_time = tour_to.present? ? tour_to.to_time : nil

      includes = includes_product ? { purchase_sale_items: :product } : :purchase_sale_items
      records_by_id =
        PurchaseSaleDetail.includes(includes).where(id: psd_ids).index_by(&:id)

      rows = psd_ids.flat_map do |psd_id|
        psd = records_by_id[psd_id]
        next [] unless psd

        items = psd.purchase_sale_items.to_a
        if tour_filtered
          items = items.select do |item|
            next false if item.expiry_date.blank?

            (tour_from_time.nil? || item.expiry_date >= tour_from_time) &&
              (tour_to_time.nil? || item.expiry_date <= tour_to_time)
          end
        end
        items.map { |item| [psd, item] }
      end

      rows.sort_by! do |_psd, item|
        pickup = item.expiry_date
        [pickup.nil? ? 1 : 0, pickup || Time.zone.at(0)]
      end
      rows
    end

    def populate_taxi_routes_footer_totals!(psd_ids)
      bill = 0.0
      driver_pay = 0.0
      taxi_sale_ride_items_scope(psd_ids).pluck(:total_sale_price, :size_4).each do |line_bill, pay_raw|
        bill += line_bill.to_f
        pay = pay_raw.to_s.strip
        driver_pay += pay.blank? || pay == '0' ? 0.0 : pay.to_f
      end
      @taxi_routes_total_bill = bill.round(2)
      @taxi_routes_total_driver_pay = driver_pay.round(2)
      @taxi_routes_total_company_remaining = (bill - driver_pay).round(2)
    end

    def taxi_sale_ride_items_scope(psd_ids)
      scope = PurchaseSaleItem.where(purchase_sale_detail_id: psd_ids)
      tour_from = params.dig(:q, :purchase_sale_items_expiry_date_gteq).presence
      tour_to = params.dig(:q, :purchase_sale_items_expiry_date_lteq).presence
      if tour_from.present? || tour_to.present?
        from_time = tour_from.present? ? tour_from.to_time : nil
        to_time = tour_to.present? ? tour_to.to_time : nil
        scope = scope.where.not(expiry_date: nil)
        scope = scope.where('purchase_sale_items.expiry_date >= ?', from_time) if from_time
        scope = scope.where('purchase_sale_items.expiry_date <= ?', to_time) if to_time
      end
      scope = apply_taxi_route_line_filters_to_items(scope)
      scope.order(Arel.sql('purchase_sale_items.expiry_date IS NULL, purchase_sale_items.expiry_date ASC'))
    end

    def apply_taxi_route_line_filters_to_items(scope)
      q = params[:q]
      return scope if q.blank?

      q = q.to_unsafe_h.stringify_keys if q.respond_to?(:to_unsafe_h)
      q = q.stringify_keys

      if (v = q[RANSACK_PAYMENT_TYPE].presence)
        scope = scope.where(size_1: v)
      end

      if (staff_id = q[RANSACK_DRIVER_STAFF].presence)
        staff = Staff.driver_active_staff.find_by(id: staff_id)
        if staff
          scope = scope.where(size_2: staff.name)
          scope = scope.where(size_3: staff.phone) if staff.phone.present?
        else
          scope = scope.none
        end
      end

      if (v = q[RANSACK_PAYMENT_STATUS].presence)
        scope = scope.where(size_7: v)
      end

      scope
    end

    def paginated_taxi_sale_ride_items(psd_ids)
      per = 50
      return PurchaseSaleItem.none.page(params[:page]).per(per) if psd_ids.blank?

      taxi_sale_ride_items_scope(psd_ids)
        .includes(:product, purchase_sale_detail: :sys_user)
        .page(params[:page]).per(per)
    end

    def taxi_sale_index_ordered_records(psd_ids, includes:)
      ordered_ids = taxi_sale_index_ordered_psd_ids(psd_ids)
      return [] if ordered_ids.blank?

      records_by_id = PurchaseSaleDetail.includes(includes).where(id: ordered_ids).index_by(&:id)
      ordered_ids.filter_map { |id| records_by_id[id] }
    end

    # Full filtered set for PDF/CSV exports — same order as the index table.
    def assign_sale_export_records!(psd_ids)
      @purchase_sale_details = taxi_sale_index_ordered_records(
        psd_ids,
        includes: [:purchase_sale_items, :sys_user]
      )
    end

    # Sale index: 50 vouchers per page. Joins would emit one row per route and
    # break Kaminari (same invoice looked "missing" when filters filled the first page).
    def paginated_taxi_sale_index_details(psd_ids)
      per = 50
      empty_page = PurchaseSaleDetail.none.page(params[:page]).per(per)
      return empty_page if psd_ids.blank?

      ordered_ids = taxi_sale_index_ordered_psd_ids(psd_ids)
      ordered_records = taxi_sale_index_ordered_records(psd_ids, includes: [:purchase_sale_items, :sys_user])

      Kaminari.paginate_array(ordered_records, total_count: ordered_ids.size).page(params[:page]).per(per)
    end

    # Splits the daterangepicker's combined "YYYY/MM/DD - YYYY/MM/DD" value
    # (submitted as q[created_at]) into created_at_gteq / created_at_lteq, then
    # removes the raw created_at key so it is never forwarded to ransack.
    # Existing gteq/lteq values (e.g. from the old_date_format inputs) win.
    def split_combined_created_at_range!(q)
      combined = q[:created_at]
      return if combined.blank?

      if combined.include?(' - ')
        gteq, lteq = combined.split(' - ', 2).map(&:strip)
        q[:created_at_gteq] = gteq if gteq.present? && q[:created_at_gteq].blank?
        q[:created_at_lteq] = lteq if lteq.present? && q[:created_at_lteq].blank?
      end
    ensure
      # Never let the bare created_at attribute reach ransack; it is not a
      # valid predicate and filters out every row.
      q.delete(:created_at)
    end

    # Show is public for QR invoices, which carry ?receivable=. Print links
    # from the sales list used to omit it, so a logged-out request looked up
    # the voucher on the primary database and raised RecordNotFound.
    def ensure_public_show_tenant
      return if current_user.present?
      return if RequestStore.store[:company_type].present?

      authenticate_user!
    end

    # Use callbacks to share common setup or constraints between actions.
    def set_purchase_sale_detail
      @purchase_sale_detail = PurchaseSaleDetail.find(params[:id])
    end

    def rawahel_nusuk_print_pdf(pdf_title)
      request.format = 'pdf'
      respond_to do |format|
        format.pdf do
          page_size = @pos_setting.purchase_sale_detail_show_page_size.presence || 'A4'
          render pdf: pdf_title,
                 template: print_pdf_template,
                 layout: 'pdf.html',
                 page_size: page_size,
                 **PosBrandingWickedPdf.margins(@pos_setting),
                 encoding: 'UTF-8',
                 footer: PosBrandingWickedPdf.footer_for_pdf(@pos_setting),
                 show_as_html: params[:debug].present?
        end
      end
    end

    def taxi_sale_invoice_pdf_name
      label = @purchase_sale_detail.l_c.presence ||
              @purchase_sale_detail.sys_user&.name.presence ||
              'Sale'
      "#{label} Invoice ##{@purchase_sale_detail.id} # #{SecureRandom.hex(2)}"
    end

    def user_type(id)
      SysUser.find(id).user_group
    end

    def set_user
      created_by_ids = current_user&.created_by_ids_list_to_view
      roles_mask = current_user&.allowed_to_view_roles_mask_for
      @users = User.where(roles_mask: roles_mask).where('company_type=? or created_by_id=?', current_user&.company_type,
                                                        created_by_ids)
    end

    def taxi_product_sale?
      return true if params[:product].present?

      items_attrs = params.dig(:purchase_sale_detail, :purchase_sale_items_attributes)
      return false if items_attrs.blank?

      items_hash = items_attrs.respond_to?(:to_unsafe_h) ? items_attrs.to_unsafe_h : items_attrs
      return false unless items_hash.is_a?(Hash)

      items_hash.any? do |_, attrs|
        raw = attrs.respond_to?(:to_unsafe_h) ? attrs.to_unsafe_h : attrs
        raw = raw.stringify_keys
        next false if ActiveModel::Type::Boolean.new.cast(raw['_destroy'])
        raw['product_id'].present?
      end
    end

    def assign_taxi_trip_dates_from_products!(purchase_sale_detail)
      expiry_dates = ordered_taxi_product_expiry_dates(purchase_sale_detail)
      return if expiry_dates.empty?

      purchase_sale_detail.start_date = expiry_dates.min
      purchase_sale_detail.end_date = expiry_dates.max
    end

    def persist_taxi_trip_dates_from_products!(purchase_sale_detail)
      items = purchase_sale_detail.purchase_sale_items
                                  .where.not(expiry_date: nil)
                                  .where.not(purchase_sale_type: PurchaseSaleItem.purchase_sale_types[:Return_type])
                                  .order(:id)
      return if items.empty?

      expiry_dates = items.map(&:expiry_date)
      start_at = expiry_dates.min
      end_at = expiry_dates.max
      return if purchase_sale_detail.start_date == start_at && purchase_sale_detail.end_date == end_at

      purchase_sale_detail.update_columns(start_date: start_at, end_date: end_at)
    end

    def ordered_taxi_product_expiry_dates(purchase_sale_detail)
      from_params = expiry_dates_from_nested_item_params
      return from_params if from_params.any?

      purchase_sale_detail.purchase_sale_items.reject do |item|
        item.marked_for_destruction? || item.purchase_sale_type == 'Return_type' || item.expiry_date.blank?
      end.map(&:expiry_date)
    end

    def expiry_dates_from_nested_item_params
      items_attrs = params.dig(:purchase_sale_detail, :purchase_sale_items_attributes)
      return [] if items_attrs.blank?

      items_attrs = items_attrs.to_unsafe_h if items_attrs.respond_to?(:to_unsafe_h)
      items_attrs.sort_by { |key, _| key.to_s }.filter_map do |_, attrs|
        raw = attrs.respond_to?(:to_unsafe_h) ? attrs.to_unsafe_h : attrs
        raw = raw.stringify_keys
        next if ActiveModel::Type::Boolean.new.cast(raw['_destroy'])
        next if raw['purchase_sale_type'] == 'Return_type'

        parse_nested_item_expiry_date(raw)
      end.compact
    end

    def parse_nested_item_expiry_date(attrs)
      return Time.zone.parse(attrs['expiry_date'].to_s) if attrs['expiry_date'].present?

      year = attrs['expiry_date(1i)']
      return nil if year.blank?

      Time.zone.local(
        year.to_i,
        (attrs['expiry_date(2i)'] || 1).to_i,
        (attrs['expiry_date(3i)'] || 1).to_i,
        (attrs['expiry_date(4i)'] || 0).to_i,
        (attrs['expiry_date(5i)'] || 0).to_i
      )
    rescue ArgumentError
      nil
    end

    def build_purchase_sale_detail_query_hscheme
      PurchaseSaleDetail.includes(
        :sys_user,
        :ledger_book,
        order: :order_items,
        purchase_sale_items: [product: :item_type]
      ).where(transaction_type: 'Sale').ransack(params[:q])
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
          :makkah_hotel,
          :madinah_hotel,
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
          :start_date,
          :end_date,
          :qr_code,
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
          ],
          contacts_attributes:[
            :id,
            :address,
            :mobile,
            :fax,
            :country_id,
            :city_id,
            :contactable_id,
            :contactable_type,
            :_destroy
          ],
          purchase_sale_hotel_details_attributes: [
            :id,
            :city,
            :details,
            :position,
            :_destroy
          ]
        )
    end
end