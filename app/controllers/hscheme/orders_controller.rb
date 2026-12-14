class Hscheme::OrdersController < ApplicationController
  # Retired: orders live in sale_orders / purchase_orders (see RetiredLegacyScreen).
  include RetiredLegacyScreen::Orders

  before_action :set_order, only: %i[show edit update destroy transfer booking_print booking_cancel booking_pending allotment_letter delete_unpaid_installments]
  skip_before_action :authenticate_user!, only: [:show]
  before_action :check_access, except: [:show]
  before_action :set_user, only: %i[new edit]

  def biller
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
      redirect_to auto_print_hscheme_orders_path
    end
  end

  def index
    if params[:sale].present? && params[:booking_stats_period].present? && request.xhr?
      return render_booking_stats_partial
    end

    @accounts = Account.all
    @products = Product.all
    @suppliers = SysUser.where(user_group: %w[Supplier Both Own])
    @customers = SysUser.where(user_group: %w[Customer Supplier Both Salesman])
    @staff_ledger_commission = Order.joins(purchase_sale_details: [salary_details: :staff_ledger_book]).group(:id).sum(:credit)
    @created_at_gteq = params.dig(:q, :created_at_gteq).presence || DateTime.current.beginning_of_month
    @created_at_lteq = params.dig(:q, :created_at_lteq).presence || DateTime.now
    @created_at_lteq = @created_at_lteq.to_date.end_of_day if @created_at_lteq.present?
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
      assign_order_financial_summary_totals
      assign_booking_stats_cards if params[:sale].present?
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
    @products = Product.all
    @created_at_gteq = DateTime.current.beginning_of_month
    @created_at_lteq = DateTime.now
    psd_items = PurchaseSaleItem.joins(purchase_sale_detail: :order).where('order.id': @order.id).where.not(product_id: @pos_setting&.extra_settings&.try(:[], 'fine_extra_products'))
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
    if params[:reciept].present? && @pos_setting&.extra_settings&.try(:[], 'booking_dynamic_receipt').present?
      print_pdf(@order&.sys_user&.name.to_s + ' Order-Detail', nil, 'A4')
    elsif params[:demarcation].present?
      print_pdf(@order&.sys_user&.name.to_s + ' Order-Detail', 'pdf.html', 'A4')
    else
      if params[:page_size].present? && params[:style].present?
        print_pdf(@order&.sys_user&.name.to_s + ' Order-Detail', 'pdf.html', 'A3')
      elsif params[:page_size].present?
        print_pdf(@order&.sys_user&.name.to_s + ' Order-Detail', 'pdf.html', 'A3')
      elsif @pos_setting.sys_type == 'FastFood'
        render partial: '/orders/fast_food/create'
      else
        print_pdf(@order&.sys_user&.name.to_s + ' Order-Detail', 'pdf.html', 'A4')
      end
    end
  end

  def booking_reciept
    @order = Order.find(params[:order_id])
    request.format = 'pdf'
    respond_to do |format|
      format.html
      format.pdf do
        render pdf: 'booking_reciept',
               template: 'hscheme/orders/booking_reciept.pdf.erb',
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

  def booking_confirm_receipt
    @order = Order.find(params[:order_id])
    request.format = 'pdf'  
    respond_to do |format|
      format.html
      format.pdf do
        render pdf: 'booking_confirm_receipt',
               template: 'hscheme/orders/booking_confirm_receipt.pdf.erb',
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



  
  def booking_form_print
    @order = Order.find(params[:order_id])
    request.format = 'pdf'  
    respond_to do |format|
      format.html
      format.pdf do
        render pdf: 'booking_form_print',
               template: 'hscheme/orders/booking_form_print.pdf.erb',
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

  def apartment_booking_form_pdf
    @order = Order.find(params[:order_id])
    assign_booking_form_2_variables
    request.format = 'pdf'
    respond_to do |format|
      format.html
      format.pdf do
        render pdf: booking_form_2_filename,
               template: 'hscheme/orders/booking_form_2',
               layout: false,
               page_size: 'A4',
               orientation: 'Portrait',
               margin: {
                 margin_top: 8,
                 margin_right: 8,
                 margin_bottom: 0,
                 margin_left: 8
               },
               encoding: 'UTF-8',
               show_as_html: params[:debug].present?
      end
    end
  end
  
  
  def booked_plot_report
    @orders = Order.joins(:purchase_sale_details).includes(:purchase_sale_details).where('purchase_sale_details.deposit_type': 'Plot Allotment')
   
    request.format = 'pdf'  
    respond_to do |format|
      format.html
      format.pdf do
        render pdf: 'booked_plot_report',
               template: 'hscheme/orders/booked_plot_report.pdf.erb',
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
    @order = params[:order].present? ? Order.new(order_params) : Order.new
    @item_types = ItemType.all
    @order.order_items.build
    @order.property_plans.build
    @suppliers = SysUser.where(user_group: %w[Supplier Both Own])
    @customers = SysUser.where(user_group: %w[Customer Both Salesman])
    @items = Item.all
    products_not_used_in_orders = Product.left_outer_joins(:order_items).where(order_items: { id: nil })
    products_used_in_canceled_orders = Product.joins(order_items: :order).where(orders: { status: 'Cancel' })
    @products = products_not_used_in_orders + products_used_in_canceled_orders
    @products = @products.uniq.sort_by(&:id)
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
    products_not_used_in_orders = Product.left_outer_joins(:order_items).where('order_items.id IS NULL OR products.id = ?', @order&.order_items&.first&.product_id)
    products_used_in_canceled_orders = Product.joins(order_items: :order).where(orders: { status: 'Cancel' })
    @products = products_not_used_in_orders + products_used_in_canceled_orders
    @products = @products.uniq.sort_by(&:id)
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
        PaymentBalanceJob.set(wait: 1.minutes).perform_later(current_user.superAdmin.company_type)
        if params[:commit] == 'Save with Print'
          if @pos_setting.sys_type == 'FastFood'
            format.html { render partial: '/orders/fast_food/create' }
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
          if user_type(@sysuser.id) != 'Supplier'
            @ledger_book = LedgerBook.new(sys_user_id: @sysuser.id, debit: 0, credit: order_params[:amount].to_i,
                                          balance: fullbalance, comment: 'Booking #' + psd.to_s + '  ||  ' + order_params['created_at(3i)'] + '/' + order_params['created_at(2i)'] + '/' + order_params['created_at(1i)'] + ' ' + @time.strftime('at %I:%M%p'), order_id: @order.id)
            @ledger_book.save!
          else
            @ledger_book = LedgerBook.new(sys_user_id: @sysuser.id, debit: order_params[:amount].to_i, credit: 0,
                                          balance: fullbalance, comment: 'Booking #' + psd.to_s + '  ||  ' + order_params['created_at(3i)'] + '/' + order_params['created_at(2i)'] + '/' + order_params['created_at(1i)'] + ' ' + @time.strftime('at %I:%M%p'), order_id: @order.id)
            @ledger_book.save!
          end
          format.html do
            redirect_to session.delete(:redirect_url) || request.referer,
                        notice: 'Sale Order was successfully created.'
          end
        else
          @ledger_book = LedgerBook.new(sys_user_id: @sysuser.id, debit: 0, credit: order_params[:amount].to_i,
                                        balance: fullbalance, comment: 'Booking #' + psd.to_s + '  ||  ' + order_params['created_at(3i)'] + '/' + order_params['created_at(2i)'] + '/' + order_params['created_at(1i)'] + ' ' + @time.strftime('at %I:%M%p'), order_id: @order.id, account_id: @order.account_id)
          @ledger_book.save!
          format.html { redirect_to session.delete(:redirect_url) || request.referer, notice: 'Purchase Order was successfully created.' }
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
        if params[:commit] == 'Save with Print'
          if @pos_setting.sys_type == 'FastFood'
            format.html { render partial: '/orders/fast_food/create' }
          else
            request.format = 'pdf'
            format.pdf do
              print_pdf('Order Detail', 'pdf.html', 'A4')
            end
          end
        end

        UserLedgerBookJob.perform_later(current_user.superAdmin.company_type, @order.sys_user_id)
        AccountPaymentJob.perform_later(current_user.superAdmin.company_type, @order.account_id)

        if @order.transaction_type == 'Sale'
          if @pos_setting.sys_type == 'FastFood'
            format.html do
              redirect_to biller_hscheme_orders_path(sale: :true), notice: 'Sale order detail was successfully updated.'
            end
          else
            format.html { redirect_to session.delete(:redirect_url) || request.referer, notice: 'Sale order detail was successfully updated.' }
          end
          if @pos_setting.sms_templates.present? && @pos_setting.sms_templates['update_order'].present?
            send_sms(@order.sys_user&.contact&.phone_with_comma, @pos_setting.sms_templates['update_order'], '',
                     '')
          end
        else
          format.html { redirect_to session.delete(:redirect_url) || request.referer, notice: 'Purchase order detail was successfully updated.' }
        end
        format.json { render :show, status: :ok, location: @order }
      else
        format.html { render :edit }
        format.json { render json: @order.errors, status: :unprocessable_entity }
      end
    end
  end

  def destroy
    type = @order.transaction_type
    @order.destroy
    UserLedgerBookJob.perform_later(current_user.superAdmin.company_type, @order.sys_user_id)
    AccountPaymentJob.perform_later(current_user.superAdmin.company_type, @order.account_id)
    if type == 'Purchase'
      respond_to do |format|
        format.html { redirect_to hscheme_orders_path, notice: 'Purchase Order detail was successfully destroyed.' }
        format.json { head :no_content }
        format.js   { render layout: false }
      end
    else
      respond_to do |format|
        format.html do
          redirect_to hscheme_orders_path(sale: true), notice: 'Purchase Order detail was successfully destroyed.'
        end
        format.json { head :no_content }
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
    respond_to(&:js)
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

  def render_booking_stats_partial
    assign_booking_stats_cards
    render partial: 'hscheme/orders/index_partial/booking_stats_cards', layout: false
  end

  def assign_booking_stats_cards
    @booking_stats_period = params[:booking_stats_period].presence || 'full_cycle'
    start_date, end_date = booking_stats_period_range(@booking_stats_period)
    totals = booking_totals_for_search_params(booking_stats_q_params(start_date, end_date))

    @booking_stats_cards = [
      {
        title: 'Bookings',
        value: totals[:booking_count],
        icon: 'fa-clipboard-list',
        theme: 'all',
        hint: 'Count'
      },
      {
        title: 'Bill',
        value: totals[:total_bill].round(2),
        icon: 'fa-money-bill-alt',
        theme: 'future',
        hint: 'Amount'
      },
      {
        title: 'Received',
        value: totals[:total_received].round(2),
        icon: 'fa-hand-holding-usd',
        theme: 'complete',
        hint: 'Amount'
      },
      {
        title: 'Remaining',
        value: totals[:remaining],
        icon: 'fa-wallet',
        theme: 'today',
        hint: 'Amount'
      },
      {
        title: 'Cancel Plots',
        value: totals[:cancel_plot],
        icon: 'fa-ban',
        theme: 'past',
        hint: 'Cancel count'
      }
    ]
  end

  def booking_stats_period_range(period)
    now = DateTime.current
    case period
    when 'this_week'
      [now.beginning_of_week, now]
    when 'this_year'
      [now.beginning_of_year, now]
    when 'full_cycle'
      earliest = Order.where(transaction_type: 'Sale').minimum(:created_at)
      [earliest&.beginning_of_day || now.beginning_of_year, now]
    else
      [now.beginning_of_month, now]
    end
  end

  def booking_totals_for_search_params(q_params)
    q_params = q_params.stringify_keys
    if q_params['created_at_lteq'].present?
      q_params = q_params.deep_dup
      q_params['created_at_lteq'] = q_params['created_at_lteq'].to_date.end_of_day
    end

    order_total = Order.where(transaction_type: 'Sale').ransack(q_params).result
    order_purchase_total = Order.includes(:purchase_sale_details).where(transaction_type: 'Sale').ransack(q_params).result
    total_bill = order_total.sum(:total_bill).to_f
    total_received = order_total.sum(:amount).to_f + order_purchase_total.sum('purchase_sale_details.amount').to_f
    discount = order_total.sum(:discount_price).to_f + order_purchase_total.sum('purchase_sale_details.discount_price').to_f

    {
      booking_count: order_total.count,
      total_bill: total_bill,
      total_received: total_received,
      discount: discount,
      remaining: (total_bill - (total_received + discount)).round(2),
      cancel_plot: order_total.where(status: 'Cancel').count
    }
  end

  def booking_stats_q_params(start_date, end_date)
    q_params = if params[:q].present?
                 params[:q].to_unsafe_h.deep_dup
               else
                 {}
               end
    q_params['created_at_gteq'] = start_date
    q_params['created_at_lteq'] = end_date.end_of_day
    q_params
  end

  def assign_booking_form_2_variables
    @product = @order.order_items&.first&.product
    @contact = @order.sys_user&.contact
    @property_plan = @order.property_plans&.first
    installments = @property_plan&.property_installments&.to_a || []
    psd_records = @order.purchase_sale_details.to_a
    psd_amount = psd_records.sum { |p| p.amount.to_f }
    psd_discount = psd_records.sum { |p| p.discount_price.to_f }
    @total_received = @order.amount.to_i + psd_amount.to_i
    @total_bill = (@order.total_bill.to_f - psd_discount).round(2)
    @square_feet = @product&.square_feet.to_f
    @rate_per_sqft = @square_feet.positive? ? (@total_bill / @square_feet).round(2) : 0
    @company_title = @pos_setting.display_name.presence || @pos_setting.name
    @company_subtitle = @pos_setting.extra_settings&.dig('pdf_subtitle').presence || @pos_setting.invoice_note.to_s.strip.truncate(80)
    @company_address = @pos_setting.address
    @company_phone = @pos_setting.phone
    @company_email = @pos_setting.extra_settings&.dig('email')

    installment_amount = lambda do |type|
      installments.select { |i| i.installment_type == type }.sum { |i| i.installment_price.to_f }
    end

    @monthly_total = installment_amount.call('Monthly Installment')
    @six_month_total = installment_amount.call('Six Month Installment')
    @down_payment = installment_amount.call('Down Payment')
    @down_payment = @property_plan.advance.to_f if @down_payment.zero? && @property_plan&.advance.present?
    @confirmation_amount = @property_plan&.booking.to_f
    @structure_amount = installment_amount.call('At Grey Structure')
    @structure_amount = @property_plan.grey.to_f if @structure_amount.zero? && @property_plan&.grey.present?
    @possession_amount = installment_amount.call('Possession')
    @possession_amount = @property_plan.possession.to_f if @possession_amount.zero? && @property_plan&.possession.present?
    @balloon_amount = installment_amount.call('Balloon Payment')
    @schedule_total = @down_payment + @confirmation_amount + @monthly_total + @six_month_total +
                      @structure_amount + @balloon_amount + @possession_amount
    @schedule_total = @total_bill if @schedule_total.zero? && @total_bill.positive?
  end

  def booking_form_2_filename
    @company_title.to_s.gsub(/[^0-9A-Za-z]+/, '_').squeeze('_').upcase + '_Booking_Form'
  end

  # Use callbacks to share common setup or constraints between actions.
  def set_order
    is_guid = params[:id].match(/\D/) ? true : false

    @order = if params[:action].eql?('show') && is_guid
              Order.find_by(guid: params[:id])
             else
              Order.find(params[:id])
             end
  end

  def download_orders_csv_file
    headers = ['#', 'Customers', 'Plots', 'Total bill', 'Received', 'Remaining', 'Discount', 'Date', 'Summary']

    rows = @q.result.map do |order|
      voucher_id = order.voucher_id.to_s+'#'+order.id.to_s
      customer = order&.sys_user&.father.present? ? (order&.sys_user&.name.to_s + ' ' + order&.sys_user&.suffix.to_s + ' ' + order&.sys_user&.father.to_s) : order&.sys_user&.name.to_s
      plot = order.order_items&.last&.product&.title
      total_bill = order.total_bill.to_f.round(2)
      received = order.amount.to_i+order.purchase_sale_details.sum(:amount).to_i
      remaining = (order.total_bill.to_f.round(2))-(order.amount.to_i+order.purchase_sale_details.sum(:amount).to_i)
      discount = order.purchase_sale_details.sum(:discount_price).to_f.round(2)
      date = order.created_at ? order.created_at.strftime('%d/%b/%y,%I:%M') : '-'
      comment = order.comment
      [voucher_id, customer, plot, total_bill, received, remaining, discount, date, comment]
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

  def assign_order_financial_summary_totals
    active_orders = @order_total.where.not(status: :Cancel)
    cancel_orders = @order_total.where(status: :Cancel)
    active_purchase_orders = @order_purchase_total.where.not(status: :Cancel)
    cancel_purchase_orders = @order_purchase_total.where(status: :Cancel)

    @order_active_financial_summary = financial_summary_for_orders(active_orders, active_purchase_orders)
    @order_cancel_financial_summary = financial_summary_for_orders(cancel_orders, cancel_purchase_orders)
    @order_net_financial_summary = financial_summary_difference(@order_active_financial_summary, @order_cancel_financial_summary)

    @order_total_bill_count = @order_active_financial_summary[:total_bill] + @order_cancel_financial_summary[:total_bill]
    @order_total_received_count = @order_active_financial_summary[:total_received] + @order_cancel_financial_summary[:total_received]
    @order_discount_count = @order_active_financial_summary[:discount] + @order_cancel_financial_summary[:discount]
  end

  def financial_summary_for_orders(orders, purchase_orders)
    total_bill = orders.sum(:total_bill).to_f
    total_received = orders.sum(:amount).to_f + purchase_orders.sum('purchase_sale_details.amount').to_f
    discount = orders.sum(:discount_price).to_f + purchase_orders.sum('purchase_sale_details.discount_price').to_f

    {
      total_bill: total_bill,
      total_received: total_received,
      discount: discount,
      remaining: (total_bill - (total_received + discount)).round(2)
    }
  end

  def financial_summary_difference(active_summary, cancel_summary)
    total_bill = active_summary[:total_bill].to_f - cancel_summary[:total_bill].to_f
    total_received = active_summary[:total_received].to_f - cancel_summary[:total_received].to_f
    discount = active_summary[:discount].to_f - cancel_summary[:discount].to_f

    {
      total_bill: total_bill,
      total_received: total_received,
      discount: discount,
      remaining: (total_bill - (total_received + discount)).round(2)
    }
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
        :digging,
        :grey,
        :possession,
        :balloon_payment,
        :installment,
        :six_month_installment,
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
          installment_type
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
