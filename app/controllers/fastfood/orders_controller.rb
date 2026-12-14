class Fastfood::OrdersController < ApplicationController
  # Retired: orders live in sale_orders / purchase_orders (see RetiredLegacyScreen).
  include RetiredLegacyScreen::Orders

  before_action :set_order, only: %i[show edit update destroy transfer booking_print booking_cancel booking_pending allotment_letter delete_unpaid_installments booking_reciept]
  skip_before_action :authenticate_user!, only: [:show]
  before_action :check_access, except: [:show]
  before_action :set_user, only: %i[new edit]
  require 'csv'
  # GET /orders
  # GET /orders.json
  def biller
    yesterday_start_time = (Time.current-1.day).change(hour: 4, min: 0, sec: 0) # today at 12:00 PM
    yesterday_end_time = (yesterday_start_time + 1.day).change(hour: 11, min: 59, sec: 59) # tomorrow at 11:59 AM    
    @yesterday_orders = Order.where(created_at: yesterday_start_time..yesterday_end_time).count
    @yesterday_user_wise = Order.joins(sys_user: :user_type).where(created_at: yesterday_start_time..yesterday_end_time).group('user_types.title').sum('orders.total_bill')
    @yesterday_user_wise_count = Order.joins(sys_user: :user_type).where(created_at: yesterday_start_time..yesterday_end_time).group('user_types.title').count

    @yesterday_order_carriage = Order.where(created_at: yesterday_start_time..yesterday_end_time).sum(:carriage)
    @yesterday_order_discount = Order.where(created_at: yesterday_start_time..yesterday_end_time).sum(:discount_price)
    @yesterday_order_bill = Order.where(created_at: yesterday_start_time..yesterday_end_time).sum(:total_bill)


    today_start_time = Time.current.change(hour: 4, min: 0, sec: 0) # today at 12:00 PM
    today_end_time = (today_start_time + 1.day).change(hour: 11, min: 59, sec: 59) # tomorrow at 11:59 AM    
    @today_orders = Order.where(created_at: today_start_time..today_end_time).count
    @today_user_wise = Order.joins(sys_user: :user_type).where(created_at: today_start_time..today_end_time).group('user_types.title').sum('orders.total_bill')
    @today_user_wise_count = Order.joins(sys_user: :user_type).where(created_at: today_start_time..today_end_time).group('user_types.title').count

    @today_order_carriage = Order.where(created_at: today_start_time..today_end_time).sum(:carriage)
    @today_order_discount = Order.where(created_at: today_start_time..today_end_time).sum(:discount_price)
    @today_order_bill = Order.where(created_at: today_start_time..today_end_time).sum(:total_bill)

    month_start_time = Time.current.beginning_of_month
    month_end_time = Time.current.end_of_month
    @month_orders = Order.where(created_at: month_start_time..month_end_time).count
    @month_order_carriage = Order.where(created_at: month_start_time..month_end_time).sum(:carriage)
    @month_order_discount = Order.where(created_at: month_start_time..month_end_time).sum(:discount_price)
    @month_order_bill = Order.where(created_at: month_start_time..month_end_time).sum(:total_bill)

    year_start_time = Time.current.beginning_of_year
    year_end_time = Time.current.end_of_year
    @year_orders = Order.where(created_at: year_start_time..year_end_time).count
    @year_order_carriage = Order.where(created_at: year_start_time..year_end_time).sum(:carriage)
    @year_order_discount = Order.where(created_at: year_start_time..year_end_time).sum(:discount_price)
    @year_order_bill = Order.where(created_at: year_start_time..year_end_time).sum(:total_bill)

    @user_types = UserType.all
    @users = SysUser.where(user_group: %w[Customer Salesman])
    @user_list = {}
    @user_active = {}
    @user_types.each do |user_type|
      @user_list[user_type.id] = @users.where(user_type_id: user_type.id)
    end
    @users.each do |user|
      @user_active[user.id] = if user.orders.present?
                                user.orders&.last&.purchase_sale_details.present? ? 0 : 1
                              else
                                0
                              end
    end
  end

  # GET /orders
  # GET /orders.json
  def auto_print
    @user_types = UserType.all
    @users = SysUser.where(user_group: %w[Customer Salesman])
    @user_list = {}
    @user_active = {}
    @user_types.each do |user_type|
      @user_list[user_type.id] = @users.where(user_type_id: user_type.id)
    end
    @unprint = Order.where(status: 'UnPrint')
    @users.each do |user|
      @user_active[user.id] = if user.orders.present?
                                if user.orders&.last&.purchase_sale_details.present?
                                  0
                                elsif user.orders&.last.status != 'UnPrint'
                                  2
                                else
                                  1
                                end
                              else
                                0
                              end
    end

    @q = Order.where(transaction_type: 'Sale').ransack(params[:q])
    # if params[:submit_pdf_staff_without_bulk].present?
    #   respond_to do |format|
    #     request.format = 'pdf'
    #     format.html
    #     format.pdf do
    #       @pos_setting=PosSetting.first
    #       render pdf: 'Un Print list',
    #       layout: 'order_bulk.pdf',
    #       page_size: 'A4',
    #       margin_top: '0',
    #       margin_right: '0',
    #       margin_bottom: '0',
    #       margin_left: '0',
    #       footer:  {             # optional, use 'pdf_plain' for a pdf_plain.html.pdf.erb file, defaults to main layout
    #         right: '[page] of [topage]'},
    #       show_as_html: (params[:debug].present? || false)
    #     end
    #   end
    # end
  end

  def print_bulk
    @user_types = UserType.all
    @users = SysUser.where(user_group: %w[Customer Salesman])
    @user_list = {}
    @user_active = {}
    @user_types.each do |user_type|
      @user_list[user_type.id] = @users.where(user_type_id: user_type.id)
    end
    @orders = Order.where(status: 'UnPrint')
    @users.each do |user|
      if user.orders.present?
        if user.orders&.last&.purchase_sale_details.present?
          @user_active[user.id] = 0
        elsif user.orders&.last.status != 'UnPrint'
          @user_active[user.id] = 2
          order = user.orders&.last
          order.update(status: 'UnClear') if order.present?
        else
          @user_active[user.id] = 1
        end
      else
        @user_active[user.id] = 0
      end
    end

    if @orders.present?
      print_pdf('Order Detail', 'order_bulk.pdf.erb', 'A8', true)
    else
      redirect_to auto_print_fastfood_orders_path
    end
  end

  # GET /orders
  # GET /orders.json
  def index
    @created_at_gteq = DateTime.current.beginning_of_month
    @created_at_lteq = DateTime.now
    @accounts = Account.all
    @products = Product.all
    @suppliers = SysUser.where(user_group: %w[Supplier Both Own])
    @customers = SysUser.where(user_group: %w[Customer Supplier Both Salesman])
    @staff_ledger_commission = Order.joins(purchase_sale_details: [salary_details: :staff_ledger_book]).group(:id).sum(:credit)
    if params[:q].present?
      @created_at_gteq = params[:q][:created_at_gteq] if params[:q][:created_at_gteq].present?
      @created_at_lteq = params[:q][:created_at_lteq] if params[:q][:created_at_lteq].present?
      if params[:q][:created_at_lteq].present?
        params[:q][:created_at_lteq] =
          params[:q][:created_at_lteq].to_date.end_of_day
      end
    end
    @transaction_type_order_logs = params[:sale].present? ? 'Sale' : 'Purchase'
    if params[:purchase_submit].present? or params[:sale_submit].present?
      product_id = params[:q][:purchase_sale_items_product_product_id].present? ? params[:q][:purchase_sale_items_product_product_id] : @products
      if params[:sale_submit].present?
        @products_sale = OrderItem.joins(:product).where(product_id: product_id,
                                                         created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day).group(:title).sum(:total_sale_price)
        @products_sale_total = OrderItem.joins(:product).where(product_id: product_id,
                                                               created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day).sum(:total_sale_price)
        @products_count = OrderItem.joins(:product).where(product_id: product_id,
                                                          created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day, transaction_type: 'Sale').group(:title).sum(:quantity)
      else
        @products_sale =  OrderItem.joins(:product).where(product_id: product_id,
                                                          created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day).group(:title).sum(:total_cost_price)
        @products_sale_total = OrderItem.joins(:product).where(product_id: product_id,
                                                               created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day).sum(:total_cost_price)
        @products_count = OrderItem.joins(:product).where(product_id: product_id,
                                                          created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day, transaction_type: 'Purchase').group(:title).sum(:quantity)
      end
      request.format = 'pdf'
      print_pdf('Orders Detail', 'pdf.html', 'A4')
    else
      params[:sale].present? ? @q = Order.includes(:purchase_sale_details).where(transaction_type: 'Sale').ransack(params[:q]) : @q = Order.includes(:purchase_sale_details).where(transaction_type: 'Purchase').ransack(params[:q])
      params[:sale].present? ? @q_total = Order.ransack(params[:q]) : @q_total = Order.where(transaction_type: 'Purchase').ransack(params[:q])
      @q.sorts = 'id desc' if @q.result.count > 0 && @q.sorts.empty?
      @orders = @q.result.page(params[:page])
      @order_total = @q_total.result
      @order_purchase_total = @q.result
      @order_total_bill_count = @order_total.sum(:total_bill)
      @order_total_received_count = @order_total.sum(:amount) + @order_purchase_total.sum('purchase_sale_details.amount')
      @order_discount_count = @order_total.sum(:discount_price) + @order_purchase_total.sum('purchase_sale_details.discount_price')
    end
    
    @pdf_template = PdfTemplate.find_by(table_name: 'order', method_name: 'index')
    total_bill_difference
    if params[:hscheme_index].present?
      @orders = @q.result
      print_pdf('Bookings Detail', 'pdf.html', 'A4', false)
    end

    if params[:csv].present?
      request.format = 'csv'
      download_orders_csv_file
    end

    @total_discounts = PurchaseSaleDetail.sum(:discount_price)
  end

  # GET /orders/1
  # GET /orders/1.json
  def show
    @product_category = ProductCategory.joins(:products).where(products: { id: @order.order_items.pluck(:product_id).uniq}).distinct
    @products = Product.all
    @grouped_products = @products.group_by(&:product_category_id).transform_keys do |category_id|
      ProductCategory.find(category_id).id
    end.transform_values do |products|
      products.map(&:title)
    end
    @created_at_gteq = DateTime.current.beginning_of_month
    @created_at_lteq = DateTime.now
    psd_items = PurchaseSaleItem.joins(purchase_sale_detail: :order).where('order.id': @order.id)
    @last_psd_item = psd_items.count > 1 ? psd_items.last : nil
    if params[:q].present?
      @created_at_gteq = params[:q][:created_at_gteq] if params[:q][:created_at_gteq].present?
      @created_at_lteq = params[:q][:created_at_lteq] if params[:q][:created_at_lteq].present?
      if params[:q][:created_at_lteq].present?
        params[:q][:created_at_lteq] =
          params[:q][:created_at_lteq].to_date.end_of_day
      end
    end
    if params[:purchase_submit].present? or params[:sale_submit].present?

      product_id = params[:q][:purchase_sale_items_product_product_id].present? ? params[:q][:purchase_sale_items_product_product_id] : @products
      if params[:sale_submit].present?
        @products_sale = OrderItem.joins(:product).where(product_id: product_id,
                                                         created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day).group(:title).sum(:total_sale_price)
        @products_sale_total = OrderItem.joins(:product).where(product_id: product_id,
                                                               created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day).sum(:total_sale_price)
        @products_count = OrderItem.joins(:product).where(product_id: product_id,
                                                          created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day, transaction_type: 'Sale').group(:title).sum(:quantity)
      else
        @products_sale =  OrderItem.joins(:product).where(product_id: product_id,
                                                          created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day).group(:title).sum(:total_cost_price)
        @products_sale_total = OrderItem.joins(:product).where(product_id: product_id,
                                                               created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day).sum(:total_cost_price)
        @products_count = OrderItem.joins(:product).where(product_id: product_id,
                                                          created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day, transaction_type: 'Purchase').group(:title).sum(:quantity)
      end

    else
      if params[:purchase_sale_details].present?
        params[:sale].present? ? @q = Order.where(transaction_type: 'Sale').ransack(params[:q]) : @q = Order.where(transaction_type: 'Purchase').ransack(params[:q])
      else
        @q = if params[:sale].present?
               Order.where(transaction_type: 'Sale').ransack(params[:q])
             else
               Order.where(transaction_type: 'Purchase').ransack(params[:q])
             end
        @accounts = Account.all
      end
      @q.sorts = 'id desc' if @q.result.count > 0 && @q.sorts.empty?
      @orders = @q.result.page(params[:page])
      @suppliers = SysUser.where(user_group: %w[Supplier Both Own])
      @customers = SysUser.where(user_group: %w[Customer Supplier Both Salesman])
    end
    render partial: '/fastfood/orders/create'
  end

  def booking_reciept
    @products = Product.all
    @created_at_gteq = DateTime.current.beginning_of_month
    @created_at_lteq = DateTime.now
    psd_items = PurchaseSaleItem.joins(purchase_sale_detail: :order).where('order.id': @order.id)
    @last_psd_item = psd_items.count > 1 ? psd_items.last : nil
    if params[:q].present?
      @created_at_gteq = params[:q][:created_at_gteq] if params[:q][:created_at_gteq].present?
      @created_at_lteq = params[:q][:created_at_lteq] if params[:q][:created_at_lteq].present?
      if params[:q][:created_at_lteq].present?
        params[:q][:created_at_lteq] =
          params[:q][:created_at_lteq].to_date.end_of_day
      end
    end
    if params[:purchase_submit].present? or params[:sale_submit].present?

      product_id = params[:q][:purchase_sale_items_product_product_id].present? ? params[:q][:purchase_sale_items_product_product_id] : @products
      if params[:sale_submit].present?
        @products_sale = OrderItem.joins(:product).where(product_id: product_id,
                                                         created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day).group(:title).sum(:total_sale_price)
        @products_sale_total = OrderItem.joins(:product).where(product_id: product_id,
                                                               created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day).sum(:total_sale_price)
        @products_count = OrderItem.joins(:product).where(product_id: product_id,
                                                          created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day, transaction_type: 'Sale').group(:title).sum(:quantity)
      else
        @products_sale =  OrderItem.joins(:product).where(product_id: product_id,
                                                          created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day).group(:title).sum(:total_cost_price)
        @products_sale_total = OrderItem.joins(:product).where(product_id: product_id,
                                                               created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day).sum(:total_cost_price)
        @products_count = OrderItem.joins(:product).where(product_id: product_id,
                                                          created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day, transaction_type: 'Purchase').group(:title).sum(:quantity)
      end

    else
      if params[:purchase_sale_details].present?
        params[:sale].present? ? @q = Order.where(transaction_type: 'Sale').ransack(params[:q]) : @q = Order.where(transaction_type: 'Purchase').ransack(params[:q])
      else
        @q = if params[:sale].present?
               Order.where(transaction_type: 'Sale').ransack(params[:q])
             else
               Order.where(transaction_type: 'Purchase').ransack(params[:q])
             end
        @accounts = Account.all
      end
      @q.sorts = 'id desc' if @q.result.count > 0 && @q.sorts.empty?
      @orders = @q.result.page(params[:page])
      @suppliers = SysUser.where(user_group: %w[Supplier Both Own])
      @customers = SysUser.where(user_group: %w[Customer Supplier Both Salesman])
    end
    request.format = 'pdf'
    respond_to do |format|
      format.html do
      render '/fastfood/orders/booking_reciept.html.erb'
      end
      format.pdf do
        render pdf: 'order-dynamic-pdf',
               template: '/fastfood/orders/booking_reciept.html.erb',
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
               show_as_html: true
      end
    end
  end

  def dynamic_pdf
    @order = Order.find(params[:order_id])
    @products = Product.all
    @created_at_gteq = DateTime.current.beginning_of_month
    @created_at_lteq = DateTime.now
    if params[:sale].present?
      @products_sale = OrderItem.joins(:product).where(product_id: @products, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day).group(:title).sum(:total_sale_price)
      @products_sale_total = OrderItem.joins(:product).where(product_id: @products, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day).sum(:total_sale_price)
      @products_count = OrderItem.joins(:product).where(product_id: @products, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "Sale").group(:title).sum(:quantity)
    else
      @products_sale = OrderItem.joins(:product).where(product_id: @products, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day).group(:title).sum(:total_cost_price)
      @products_sale_total = OrderItem.joins(:product).where(product_id: @products, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day).sum(:total_cost_price)
      @products_count = OrderItem.joins(:product).where(product_id: @products, created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day,transaction_type: "Purchase").group(:title).sum(:quantity)
    end

    @pdf_template = PdfTemplate.includes(:pdf_template_elements).find_by(table_name: 'order', method_name: 'index')
    @pdf_header = @pdf_template&.pdf_template_elements&.find_by(title: 'pdf_header')
    @account_statement = @pdf_template&.pdf_template_elements&.find_by(title: 'account_statement')
    @property_details = @pdf_template&.pdf_template_elements&.find_by(title: 'property_details')
    @payment_details = @pdf_template&.pdf_template_elements&.find_by(title: 'payment_details')
    @property_plans = @pdf_template&.pdf_template_elements&.find_by(title: 'property_plans')
    @delivery_details = @pdf_template&.pdf_template_elements&.find_by(title: 'delivery_details')
    @transfer_details = @pdf_template&.pdf_template_elements&.find_by(title: 'transfer_details')
    @web_links = @pdf_template&.pdf_template_elements&.find_by(title: 'web_links')
    @booking_qr = @pdf_template&.pdf_template_elements&.find_by(title: 'booking_qr')
    @account_signature = @pdf_template&.pdf_template_elements&.find_by(title: 'account_signature')
    @booking_qr_else = @pdf_template&.pdf_template_elements&.find_by(title: 'booking_qr_else')
    @company_signature = @pdf_template&.pdf_template_elements&.find_by(title: 'company_signature')
    @pdf_footer = @pdf_template&.pdf_template_elements&.find_by(title: 'pdf_footer')

    @pos_setting = PosSetting.first

    request.format = 'pdf'
    respond_to do |format|
      format.html
      format.pdf do
        render pdf: 'order-dynamic-pdf',
               template: 'orders/dynamic_pdf.pdf.erb',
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

  def booking_print
    @products = Product.all
    @created_at_gteq = DateTime.current.beginning_of_month
    @created_at_lteq = DateTime.now
    if params[:q].present?
      @created_at_gteq = params[:q][:created_at_gteq] if params[:q][:created_at_gteq].present?
      @created_at_lteq = params[:q][:created_at_lteq] if params[:q][:created_at_lteq].present?
      if params[:q][:created_at_lteq].present?
        params[:q][:created_at_lteq] =
          params[:q][:created_at_lteq].to_date.end_of_day
      end
    end
    if params[:purchase_submit].present? or params[:sale_submit].present?

      product_id = params[:q][:purchase_sale_items_product_product_id].present? ? params[:q][:purchase_sale_items_product_product_id] : @products
      if params[:sale_submit].present?
        @products_sale = OrderItem.joins(:product).where(product_id: product_id,
                                                         created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day).group(:title).sum(:total_sale_price)
        @products_sale_total = OrderItem.joins(:product).where(product_id: product_id,
                                                               created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day).sum(:total_sale_price)
        @products_count = OrderItem.joins(:product).where(product_id: product_id,
                                                          created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day, transaction_type: 'Sale').group(:title).sum(:quantity)
      else
        @products_sale =  OrderItem.joins(:product).where(product_id: product_id,
                                                          created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day).group(:title).sum(:total_cost_price)
        @products_sale_total = OrderItem.joins(:product).where(product_id: product_id,
                                                               created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day).sum(:total_cost_price)
        @products_count = OrderItem.joins(:product).where(product_id: product_id,
                                                          created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day, transaction_type: 'Purchase').group(:title).sum(:quantity)
      end

    else
      if params[:purchase_sale_details].present?
        params[:sale].present? ? @q = Order.where(transaction_type: 'Sale').ransack(params[:q]) : @q = Order.where(transaction_type: 'Purchase').ransack(params[:q])
      else
        @q = if params[:sale].present?
               Order.where(transaction_type: 'Sale').ransack(params[:q])
             else
               Order.where(transaction_type: 'Purchase').ransack(params[:q])
             end
        @accounts = Account.all
      end
      @q.sorts = 'id desc' if @q.result.count > 0 && @q.sorts.empty?
      if params[:q].present?
      end
      @orders = @q.result.page(params[:page])
      @suppliers = SysUser.where(user_group: %w[Supplier Both Own])
      @customers = SysUser.where(user_group: %w[Customer Supplier Both Salesman])
    end
    print_pdf('Booking Detail', 'pdf_styleless.html', 'legal')
  end

  def booking_cancel
    if @order.status != 'Cancel'
      @order.update(status: 'Cancel')
      @order.order_items.update_all(status: :open)
      purchase_sale_item = @order.purchase_sale_details&.first&.purchase_sale_items&.first
      if purchase_sale_item.present?
        # balance_to_deduct = (@order.purchase_sale_details&.first&.total_bill.to_f + @order.purchase_sale_details&.first&.carriage.to_f + @order.purchase_sale_details&.first&.loading)
        # @order.sys_user.update(balance: @order.sys_user.balance.to_f - balance_to_deduct)
        balance_commission = (@order.purchase_sale_details&.first&.carriage.to_f + @order.purchase_sale_details&.first&.loading.to_f)
        @order.purchase_sale_details&.first.tap do |purchase_sale_detail|
          purchase_sale_detail.ledger_book.update(debit: balance_commission)
          purchase_sale_detail.update(total_bill: balance_commission)
        end
        purchase_sale_item.destroy
      end
    else
      psd = @order.purchase_sale_details&.first
      order_item = @order.order_items&.first
      if psd.present?
        psd.update(total_bill: order_item&.total_sale_price)
        psd.ledger_book&.update(debit: (order_item&.total_sale_price.to_f-psd.discount_price.to_f))
        if psd.purchase_sale_items.blank?
          balance_commission = (@order.purchase_sale_details&.first&.carriage.to_f+@order.purchase_sale_details&.first&.loading.to_f)
          PurchaseSaleItem.create(purchase_sale_detail_id: psd.id, product_id: order_item.product_id,
                                  item_id: order_item.item_id, quantity: order_item.quantity.to_f,
                                  cost_price: order_item.cost_price, sale_price: (order_item.total_sale_price.to_f-balance_commission)/(order_item.marla.to_f+(order_item.square_feet.to_f/225)),
                                  marla: order_item.marla, square_feet: order_item.square_feet,
                                  purchase_sale_type: 'Sale_type', transaction_type: 'Sale',
                                  total_sale_price: (order_item.total_sale_price.to_f-balance_commission))
        end
      end
      balance_to_add = order_item&.total_sale_price.to_f
      @order.sys_user.update(balance: @order.sys_user.balance.to_f + balance_to_add)
      @order.update(status: 'Clear')
      @order.order_items.update_all(status: nil)
    end
    UserLedgerBookJob.perform_later(current_user.superAdmin.company_type, @order.sys_user_id)
    AccountPaymentJob.perform_later(current_user.superAdmin.company_type, @order.account_id)
    redirect_to session.delete(:redirect_url) || request.referer
  end

  def booking_pending
    if @order.status != 'Pending'
      @order.update(status: 'Pending')
    else
      @order.update(status: 'Clear')
    end
    redirect_to session.delete(:redirect_url) || request.referer
  end

  # GET /orders/new
  def new
    session[:redirect_url] = request.referrer
    @order = if params[:order].present?
               Order.new(order_params)
             else
               Order.new
             end
    @item_types = ItemType.all
    @order.order_items.build
    @order.property_plans.build
    @suppliers = SysUser.where(user_group: %w[Supplier Both Own])
    @customers = SysUser.where(user_group: %w[Customer Both Salesman])
    @items = Item.all
    if pos_setting_sys_type.eql?('HousingScheme')
      products_not_used_in_orders = Product.left_outer_joins(:order_items).where(order_items: { id: nil })
      products_used_in_canceled_orders = Product.joins(order_items: :order).where(orders: { status: 'Cancel' })
      @products = products_not_used_in_orders + products_used_in_canceled_orders
      @products = @products.uniq.sort_by(&:id)
    else
      @products = Product.all
    end
    @accounts = Account.all
    @account = current_user.user_account
  end

  # GET /orders/1/edit
  def edit
    session[:redirect_url] = request.referrer
    @suppliers = SysUser.where(user_group: %w[Supplier Both Own])
    @items = Item.all
    @item_types = ItemType.all
    @customers = SysUser.where(user_group: %w[Customer Both Salesman])
    if pos_setting_sys_type == 'HousingScheme'
      products_not_used_in_orders = Product.left_outer_joins(:order_items).where('order_items.id IS NULL OR products.id = ?', @order&.order_items&.first&.product_id)
      products_used_in_canceled_orders = Product.joins(order_items: :order).where(orders: { status: 'Cancel' })
      @products = products_not_used_in_orders + products_used_in_canceled_orders
      @products = @products.uniq.sort_by(&:id)
    else
      @products = Product.all
    end
    @accounts = Account.all
    @order.order_items.build if @pos_setting.sys_type == 'FastFood'
  end

  def transfer
    @suppliers = SysUser.where(user_group: %w[Supplier Both Own])
    @items = Item.all
    @item_types = ItemType.all
    @customers = SysUser.where(user_group: %w[Customer Both Salesman])
    @products = Product.all
    @accounts = Account.all
    @order.remarks.build

    @sys_user = @order.sys_user
    @user_types = UserType.all
    @cities = City.all
    @countries = Country.all
  end

  # POST /orders
  # POST /orders.json
  def create
    @order = Order.new(order_params)
    @pos_setting = PosSetting.first
    ledgerbook = LedgerBook.where(sys_user_id: order_params[:sys_user_id]).present? ? LedgerBook.where(sys_user_id: order_params[:sys_user_id]).last.balance : 0
    balance = ledgerbook
    @sysuser = SysUser.find(order_params[:sys_user_id]).present? ? SysUser.find(order_params[:sys_user_id]) : SysUser.first
    if balance == 0
      sysuser = @sysuser.present? ? @sysuser.opening_balance : 0
      balance = sysuser
    end
    bill = order_params[:total_bill].to_i - order_params[:discount_price].to_i
    # if @sysuser.user_group=="Both" && order_params[:transaction_type]=="Sale"
    fullbalance = order_params[:amount].to_i + balance.to_i
    # else
    # fullbalance=(balance.to_i)-order_params[:amount].to_i
    # end
    @time = Time.zone.now
    psd = Order.maximum(:id).present? ? Order.maximum(:id).next : 1
    @order = Order.new(order_params)
    @id = Order.where(created_at: Time.zone.now.beginning_of_day..Time.zone.now.end_of_day).count + 1
    @order.voucher_id = @id

    respond_to do |format|
      if @order.save!
        @product_category = ProductCategory.joins(:products).where(products: { id: @order.order_items.pluck(:product_id).uniq}).distinct
        @products = Product.all
        @grouped_products = @products.group_by(&:product_category_id).transform_keys do |category_id|
          ProductCategory.find(category_id).id
          end.transform_values do |products|
          products.map(&:title)
        end
    
        PaymentBalanceJob.set(wait: 1.minutes).perform_later(current_user.superAdmin.company_type)
        if params[:commit] == 'Save with Print'
          if user_type(@sysuser.id) != 'Supplier'
            @ledger_book = LedgerBook.new(sys_user_id: @sysuser.id, debit: 0, credit: order_params[:amount].to_i,
                                          balance: fullbalance, comment: 'Booking #' + psd.to_s + '  ||  ' + order_params['created_at(3i)'] + '/' + order_params['created_at(2i)'] + '/' + order_params['created_at(1i)'] + ' ' + @time.strftime('at %I:%M%p'), order_id: @order.id)
            @ledger_book.save!
          else
            @ledger_book = LedgerBook.new(sys_user_id: @sysuser.id, debit: order_params[:amount].to_i, credit: 0,
                                          balance: fullbalance, comment: 'Booking #' + psd.to_s + '  ||  ' + order_params['created_at(3i)'] + '/' + order_params['created_at(2i)'] + '/' + order_params['created_at(1i)'] + ' ' + @time.strftime('at %I:%M%p'), order_id: @order.id)
            @ledger_book.save!
          end
          if @pos_setting.sys_type == 'FastFood'
            format.html { render partial: '/fastfood/orders/create', layout: false }
          elsif @pos_setting.sys_type != 'MobileShop'
            request.format = 'pdf'
            format.pdf do
              print_pdf('Order Detail', 'pdf.html', 'A8', true)
            end
          else
            request.format = 'pdf'
            format.pdf do
              print_pdf('Order Detail', 'pdf.html', 'A4', true)
            end
          end
        else
          @ledger_book = LedgerBook.new(sys_user_id: @sysuser.id, debit: 0, credit: order_params[:amount].to_i,
                                        balance: fullbalance, comment: 'Booking #' + psd.to_s + '  ||  ' + order_params['created_at(3i)'] + '/' + order_params['created_at(2i)'] + '/' + order_params['created_at(1i)'] + ' ' + @time.strftime('at %I:%M%p'), order_id: @order.id, account_id: @order.account_id)
          @ledger_book.save!
          format.html do
            redirect_to session.delete(:redirect_url).presence || biller_fastfood_orders_path,
                        notice: 'Order was successfully created.'
          end
        end
        format.json { render :show, status: :created, location: @order }
        if @pos_setting.sms_templates.present? && @pos_setting.sms_templates['new_order'].present?
          send_sms(@order.sys_user&.contact&.phone_with_comma, @pos_setting.sms_templates['new_order'], '',
                   '')
        end
      else
        format.html { render :new }
        format.json { render json: @order.errors, status: :unprocessable_entity }
      end
    end
  end

  # PATCH/PUT /orders/1
  # PATCH/PUT /orders/1.json
  def update
    @pos_setting = PosSetting.first
    if params[:commit] == 'Transfer'
      order_params[:remarks_attributes].each do |a|
        @order.sys_user.update(name: a.last[:body]) if a.last[:body].present?
      end

      # order.sys_user.name=
    end
    respond_to do |format|
      if @order.update!(order_params)        
        @order.update(status: 'UnPrint')
        @product_category = ProductCategory.joins(:products).where(products: { id: @order.order_items.pluck(:product_id).uniq}).distinct
        @products = Product.all
        @grouped_products = @products.group_by(&:product_category_id).transform_keys do |category_id|
          ProductCategory.find(category_id).id
          end.transform_values do |products|
          products.map(&:title)
        end
        if params[:commit] == 'Save with Print'
          if @pos_setting.sys_type == 'FastFood'
            format.html { render partial: '/fastfood/orders/create', layout: false }
          else
            request.format = 'pdf'
            format.pdf do
              print_pdf('Order Detail', 'pdf.html', 'A4')
            end
          end
        else
          UserLedgerBookJob.perform_later(current_user.superAdmin.company_type, @order.sys_user_id)
          AccountPaymentJob.perform_later(current_user.superAdmin.company_type, @order.account_id)

          if @order.transaction_type == 'Sale'
            format.html do
              redirect_to session.delete(:redirect_url).presence || biller_fastfood_orders_path,
                          notice: 'Sale order detail was successfully updated.'
            end
            if @pos_setting.sms_templates.present? && @pos_setting.sms_templates['update_order'].present?
              send_sms(@order.sys_user&.contact&.phone_with_comma, @pos_setting.sms_templates['update_order'], '',
                       '')
            end
          else
            format.html do
              redirect_to session.delete(:redirect_url).presence || biller_fastfood_orders_path,
                          notice: 'Purchase order detail was successfully updated.'
            end
          end
        end

        if params[:commit] == 'Save with Print'
          UserLedgerBookJob.perform_later(current_user.superAdmin.company_type, @order.sys_user_id)
          AccountPaymentJob.perform_later(current_user.superAdmin.company_type, @order.account_id)
          if @pos_setting.sms_templates.present? && @pos_setting.sms_templates['update_order'].present? && @order.transaction_type == 'Sale'
            send_sms(@order.sys_user&.contact&.phone_with_comma, @pos_setting.sms_templates['update_order'], '', '')
          end
        end
        format.json { render :show, status: :ok, location: @order }
      else
        format.html { render :edit }
        format.json { render json: @order.errors, status: :unprocessable_entity }
      end
    end
  end

  # DELETE /orders/1
  # DELETE /orders/1.json
  def destroy
    type = @order.transaction_type
    # @order.order_items.destroy_all if @order.order_items.present?
    # @order.payment.destroy_all if @order.payment.present?
    # @order.ledger_book.destroy if @order.ledger_book.present?
    @order.destroy
    UserLedgerBookJob.perform_later(current_user.superAdmin.company_type, @order.sys_user_id)
    AccountPaymentJob.perform_later(current_user.superAdmin.company_type, @order.account_id)
    if type == 'Purchase'
      respond_to do |format|
        format.html { redirect_to biller_fastfood_orders_path, notice: 'Order detail was successfully destroyed.' }
        format.json { head :no_content }
        format.js   { render layout: false }
      end
    else
      respond_to do |format|
        format.html do
          redirect_to biller_fastfood_orders_path, notice: 'Order detail was successfully destroyed.'
        end
        format.json { head :no_content }
        # format.js   { render layout: false }
      end
    end
  end

  def user_type(id)
    SysUser.find(id).user_group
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
    @q = PaperTrail::Version.where(item_id: Order.where(transaction_type: params[:type]),
                                   item_type: 'Order').order('created_at desc').ransack(params[:q])
    @order_logs = @q.result.page(params[:page])
    respond_to do |format|
      format.js
    end
  end

  def allotment_letter
    @pdf_template = PdfTemplate.find_by(title: 'AllotmentLetter')
    respond_to do |format|
      request.format = 'pdf'
      format.pdf do
        print_pdf("Allotment-Letter-of-#{@order.sys_user&.name}", nil, 'A4')
      end
    end
  end

  def delete_unpaid_installments
    installments = @order.property_plans.first.property_installments.where(due_status: [nil, 'unpaid'])
    if installments.present?
      installments.destroy_all
      flash[:alert] = 'Unpaid installments deleted successfully.'
    else
      flash[:alert] = 'No Unpaid installments available.'
    end
    redirect_to request.referrer
  end

  private

  # Use callbacks to share common setup or constraints between actions.
  def set_order
    @order = Order.find(params[:id])
  end
  def download_orders_csv_file
    headers = ['#', 'Customers', 'Plots', 'Total bill', 'Received', 'Remaining', 'Discount', 'Date', 'Summary']

    rows = @q.result.map do |order|
      voucher_id = order.voucher_id.to_s+'#'+order.id.to_s
      customer = order&.sys_user&.father.present? ? (order&.sys_user&.name.to_s + ' ' + order&.sys_user&.suffix.to_s + ' ' + order&.sys_user&.father.to_s) : order&.sys_user&.name.to_s
      plot = order.order_items&.last&.product&.title
      total_bill = order.total_bill.to_f.round(2) rescue 0
      received = order.amount.to_i+order.purchase_sale_details.sum(:amount).to_i
      remaining = (order.total_bill.to_f.round(2))-(order.amount.to_i+order.purchase_sale_details.sum(:amount).to_i)
      discount = order.purchase_sale_details.sum(:discount_price).to_f.round(2)
      date = order.created_at ? order.created_at.strftime("%d/%b/%y,%I:%M") : "-"
     comment = order.comment
      [ voucher_id, customer, plot, total_bill, received, remaining, discount, date, comment]
    end

    csv_data = CSV.generate(headers: true) do |csv|
      csv << headers
      rows.each { |row| csv << row }
      csv << ['', 'Total:', @order_total_bill_count.to_f.round(2), @order_total_received_count.to_f.round(2), (@order_total_bill_count-@order_total_received_count).to_f.round(2), @order_discount_count.to_f.round(2), '', '', '', '']
    end

    filename = "Orders--#{Date.today}.csv"
    send_data csv_data, filename: filename, disposition: :attachment
  end

  def total_bill_difference
    orders = Order.includes(:purchase_sale_details)
    @total_bill_difference_orders = orders.filter_map do |order|
      order if order.purchase_sale_details.present? && order.purchase_sale_details&.first&.total_bill&.to_f != order.total_bill.to_f
    end    
  end
  
  def set_user
    created_by_ids = current_user&.created_by_ids_list_to_view
    roles_mask = current_user&.allowed_to_view_roles_mask_for
    @users = User.where(roles_mask: roles_mask).where('company_type=? or created_by_id=?', current_user&.company_type,
                                                      created_by_ids)
  end

  # Only allow a list of trusted parameters through.
  def order_params
    params.require(:order).permit(
      :sys_user_id,
      :transaction_type,
      :total_bill,
      :amount,
      :discount_price,
      :status,
      :comment,
      :voucher_id,
      :account_id,
      :carriage,
      :loading,
      :with_gst,
      :created_at,
      :payment_method,
      :bank_detail,
      :external_comments,
      order_images: [],
      remarks_attributes: %i[
        id
        user
        body
        message
        comment
        remark_type
        remarkable_type
        remarkable_id
      ],
      order_items_attributes: %i[
        id
        gst
        gst_amount
        purchase_sale_detail_id
        item_id
        product_id
        quantity
        cost_price
        sale_price
        status
        comment
        total_cost_price
        total_sale_price
        transaction_type
        discount_price
        purchase_sale_type
        created_at
        expiry_date
        extra_expence
        marla
        square_feet
        _destroy
      ],
      links_attributes: %i[
        id
        qrcode
        brcode
        herf
        title
        _destroy
      ],
      property_plans_attributes: [
        :id,
        :property_type,
        :area_in_marla,
        :price_per_marla,
        :total_price,
        :payment_type,
        :payment_plan,
        :no_of_installments,
        :advance,
        :high_amount_installments,
        :total_high_amount,
        :created_at,
        :updated_at,
        :order_id,
        :last_instalment,
        :due_date,
        :due_status,
        :payment_method,
        :bank_detail,
        :_destroy,
        { property_installments_attributes: %i[
          id
          property_plan_id
          installment_no
          installment_price
          high_price
          normal_price
          created_at
          updated_at
          due_date
          due_status
          payment_method
          bank_detail
          _destroy
        ] }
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
