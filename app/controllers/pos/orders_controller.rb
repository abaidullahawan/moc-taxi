# The order screens: sale orders (bookings) and purchase orders, one table each
# since the order split. Pos::SaleOrdersController and
# Pos::PurchaseOrdersController serve them and answer #order_class; the
# templates are the shared pos/orders ones, and say which side through
# sale_view? and OrdersRoutingHelper.
#
# This base is still routed at /pos/orders, where the old links point (the
# sidebar's ?sale=true, bookmarks, printed links). There it only sends a GET on
# to the side it belongs to.
class Pos::OrdersController < ApplicationController
  # The list, its totals and exports read only the user's history (HistoryAccess).
  reads_within_history only: :index
  include QueuesBalanceJobs
  include BrowserMatchedInvoicePdf
  before_action :redirect_to_order_side, if: -> { instance_of?(Pos::OrdersController) }
  before_action :set_order, only: %i[show edit update destroy transfer booking_print booking_cancel booking_pending allotment_letter delete_unpaid_installments cancel_order]
  before_action :set_archived_order, only: %i[restore really_destroy]
  skip_before_action :authenticate_user!, only: [:show]
  before_action :check_access, except: [:show]
  before_action :set_user, only: %i[new edit]
  helper_method :sale_view?
  require 'csv'

  def biller
    load_counter_users
    @users.each do |user|
      @user_active[user.id] = if user.sale_orders.present?
                                user.sale_orders.last.delivered? ? 0 : 1
                              else
                                0
                              end
    end
  end

  def auto_print
    load_counter_users
    @unprint = order_class.where(status: 'UnPrint')
    @users.each do |user|
      last = user.sale_orders.last
      @user_active[user.id] = if last.nil? then 0
                              elsif last.delivered? then 0
                              elsif last.status != 'UnPrint' then 2
                              else 1
                              end
    end
    @q = order_class.ransack(params[:q])
  end

  def print_bulk
    load_counter_users
    @orders = order_class.where(status: 'UnPrint')
    @users.each do |user|
      last = user.sale_orders.last
      if last.nil? || last.delivered?
        @user_active[user.id] = 0
      elsif last.status != 'UnPrint'
        @user_active[user.id] = 2
        last.update(status: 'UnClear')
      else
        @user_active[user.id] = 1
      end
    end

    if @orders.present?
      print_pdf('Order Detail', 'order_bulk.pdf.erb', 'A8', true)
    else
      redirect_to orders_route(:auto_print)
    end
  end

  def index
    @accounts = Account.all
    @products = Product.all
    @suppliers = SysUser.where(user_group: %w[Supplier Both Own])
    @customers = SysUser.where(user_group: %w[Customer Supplier Both Salesman])
    load_report_period
    @transaction_type_order_logs = sale_view? ? 'Sale' : 'Purchase'
    # The Product / Line Item search: each order listed once, and its lines
    # only the searched ones -- on the list, in the list PDF and CSV, and in
    # the items summary (LineSearch).
    @order_line_search = LineSearch.new(params[:q], :order_items)
    # Download report's items summary (pos/orders/_index.pdf): the ticked
    # orders' lines when any are ticked, else the period's. Printed as the
    # Export PDF beside it is (render_order_invoice, no pdf.html layout).
    if params[:items_pdf].present?
      load_product_report(order_ids: selected_ids.presence)
      return render_order_invoice("#{sale_view? ? 'Sold' : 'Purchased'} items summary #{Date.current}",
                                  'pos/orders/index', layout: false)
    else
      # ?archived= is the Archived view; ?ids= (Export PDF / CSV, or Download
      # report with rows ticked) narrows the list, its totals and its exports
      # to those.
      @archived = params[:archived].present?
      base = (@archived ? order_class.only_deleted : listed_orders).in_branches(Current.branch_ids)
      base = base.where(id: selected_ids) if params[:ids].present?
      # A Product / Line Item search lists each order once (LineSearch).
      search = ->(scope) { LineSearch.ransack(scope, params[:q], :order_items) }
      @q = search.call(base)
      @q.sorts = 'id desc' if @q.result.count.positive? && @q.sorts.empty?
      @orders = @q.result.page(params[:page])
      @order_total = search.call(base).result
      @live_count = (@archived ? search.call(listed_orders.in_branches(Current.branch_ids)).result : @order_total).count
      @archived_count = search.call(order_class.only_deleted.in_branches(Current.branch_ids)).result.count
      @order_total_bill_count = @order_total.sum(:total_bill)
      @order_total_received_count = @order_total.sum(:amount) + order_class.delivered_total(@order_total, :amount)
      @order_discount_count = @order_total.sum(:discount_price) + order_class.delivered_total(@order_total, :discount_price)
    end

    if params[:hscheme_index].present?
      @orders = @q.result
      print_pdf('Bookings Detail', 'pdf.html', 'A4', false)
    end

    # Download report: the order list itself as a PDF (pos/orders/list), over
    # the filtered result — the CSV below is the same list as a spreadsheet.
    if params[:list_pdf].present?
      @orders = @q.result.includes(:sys_user, :order_items)
      return render_order_invoice("#{sale_view? ? 'Sale' : 'Purchase'} orders #{Date.current}", 'pos/orders/list',
                                  layout: false, orientation: 'Landscape')
    end

    # Export PDF: the ticked orders' invoices, one to a page, in one file, on
    # the sales list's own Export PDF template (bulk_invoices), so they print
    # exactly as ticked sales do. Only of ticked rows -- the whole list would
    # be one render of every order on it.
    if params[:invoices_pdf].present?
      return redirect_to(orders_route(:index), alert: 'Select the orders to export first.') if selected_ids.empty?

      @purchase_sale_details_pdf = @q.result.includes(:sys_user, :order_items)
      # The file is not named for this month (load_report_period's default,
      # which BackgroundPdf adds to the name): ticked orders can be of any
      # date. A Date from / to the search was given still names it.
      @created_at_gteq = @created_at_lteq = nil
      return render_order_invoice("#{sale_view? ? 'Sale' : 'Purchase'} order invoices #{Date.current}",
                                  'v2/zerobase/purchases/bulk_invoices', layout: false, invoice: true)
    end

    return unless params[:csv].present?

    request.format = 'csv'
    download_orders_csv_file
  end

  def show
    # The order's detail page (show.html.erb) for a signed-in user — the row
    # menu's Show, and the remarks / payments links to an order. Everything
    # else still gets the PDF, as #show always gave: a ?pdf= link (the row
    # menu's and the page's own PDF actions), the print variants, and anyone
    # signed out (#show skips authenticate_user! for the links customers are
    # sent). check_access is skipped for #show for the same reason, so it runs
    # here, for the page's Edit / PDF permissions.
    if order_detail_page?
      check_access
      return
    end

    @products = Product.all
    load_report_period
    if params[:purchase_submit].present? || params[:sale_submit].present?
      load_product_report
    else
      load_order_list
    end
    if params[:reciept].present? && @pos_setting&.extra_settings&.try(:[], 'booking_dynamic_receipt').present?
      print_pdf("#{@order&.sys_user&.name} Order-Detail", nil, 'A4')
    else
      render_order_invoice("#{@order&.sys_user&.name} Order-Detail", 'pos/orders/show',
                           layout: 'pdf.html', page_size: params[:page_size].present? ? 'A3' : 'A4', invoice: true)
    end
  end

  def booking_reciept
    @order = check_history!(order_class.find(params[:order_id]))
    request.format = 'pdf'
    respond_to do |format|
      format.html
      format.pdf do
        render pdf: 'booking_reciept',
               template: 'orders/booking_reciept.pdf.erb',
               page_size: 'A4',
               orientation: 'Portrait',
               margin: pdf_margins,
               encoding: 'UTF-8',
               footer: { right: '[page] of [topage]' },
               show_as_html: params[:debug].present?
      end
    end
  end

  def dynamic_pdf
    @order = check_history!(order_class.find(params[:order_id]))
    @products = Product.all
    @created_at_gteq = DateTime.current.beginning_of_month
    @created_at_lteq = DateTime.now
    product_figures(@products)

    @pdf_template = PdfTemplate.includes(:pdf_template_elements).find_by(table_name: 'order', method_name: 'index')
    %w[pdf_header account_statement property_details payment_details property_plans delivery_details transfer_details
       web_links booking_qr account_signature booking_qr_else company_signature pdf_footer].each do |element|
      instance_variable_set("@#{element}", @pdf_template&.pdf_template_elements&.find_by(title: element))
    end
    @pos_setting = PosSetting.first

    request.format = 'pdf'
    respond_to do |format|
      format.html
      format.pdf do
        render pdf: 'order-dynamic-pdf',
               template: 'orders/dynamic_pdf.pdf.erb',
               page_size: 'A4',
               orientation: 'Portrait',
               margin: pdf_margins,
               encoding: 'UTF-8',
               footer: { right: '[page] of [topage]' },
               show_as_html: params[:debug].present?
      end
    end
  end

  def booking_print
    @products = Product.all
    load_report_period
    if params[:purchase_submit].present? || params[:sale_submit].present?
      load_product_report
    else
      load_order_list
    end
    print_pdf('Booking Detail', 'pdf_styleless.html', 'legal')
  end

  # Cancelling a booking frees its plot: the lines go back to open and the
  # first delivery loses its line, keeping only the carriage and loading it
  # charged. Un-cancelling puts the line and the bill back.
  def booking_cancel
    delivery = @order.deliveries.first
    if @order.status != 'Cancel'
      @order.update(status: 'Cancel')
      @order.order_items.update_all(status: :open)
      line = delivery&.line_items&.first
      if line.present?
        commission = delivery.carriage.to_f + delivery.loading.to_f
        delivery.ledger_book&.update(debit: commission)
        delivery.update(total_bill: commission)
        line.destroy
      end
    else
      order_item = @order.order_items.first
      if delivery.present?
        delivery.update(total_bill: order_item&.total_sale_price)
        delivery.ledger_book&.update(debit: order_item&.total_sale_price.to_f - delivery.discount_price.to_f)
        if delivery.line_items.blank?
          commission = delivery.carriage.to_f + delivery.loading.to_f
          # A plot's rate is per marla (225 sq ft to the marla); a line with no
          # area keeps its own rate.
          area = order_item.marla.to_f + (order_item.square_feet.to_f / 225)
          delivery.line_items.create(product_id: order_item.product_id, item_id: order_item.item_id,
                                     quantity: order_item.quantity.to_f, cost_price: order_item.cost_price,
                                     sale_price: area.positive? ? (order_item.total_sale_price.to_f - commission) / area : order_item.sale_price,
                                     marla: order_item.marla, square_feet: order_item.square_feet,
                                     purchase_sale_type: 'Sale_type', kind: delivery.kind,
                                     total_sale_price: order_item.total_sale_price.to_f - commission)
        end
      end
      @order.sys_user.update(balance: @order.sys_user.balance.to_f + order_item&.total_sale_price.to_f)
      @order.update(status: 'Clear')
      @order.order_items.update_all(status: nil)
    end
    # The delivery's own bill and paid amount move with it, on its party, its
    # account and the Sale account.
    queue_balance_jobs(sys_user_ids: [@order.sys_user_id, delivery&.sys_user_id],
                       account_ids: [@order.account_id, delivery&.account_id, delivery&.bill_account_id])
    redirect_to session.delete(:redirect_url) || request.referer
  end

  # An order's Cancel / Restore (the row menu), on either side. Only its status
  # moves: Cancel Orders is the list of status Cancel, and Restore puts it back
  # on Orders List as Clear. Nothing else changes, because the order's bill was
  # never booked -- only an advance paid on it, which stays on the ledger.
  # An order with deliveries is not cancelled: those are real sales or
  # purchases, to be returned or archived on their own screens first.
  def cancel_order
    unless check_can_update(@module_permission)
      return redirect_back(fallback_location: orders_route(:index), alert: 'You cannot cancel this order.')
    end

    if @order.Cancel?
      if (plot = rebooked_plot)
        return redirect_back(fallback_location: orders_route(:index),
                             alert: "Order ##{@order.id} cannot be restored: #{plot.title} is booked on another order.")
      end

      @order.update(status: 'Clear')
      notice = "Order ##{@order.id} restored to the orders list."
    elsif @order.delivered?
      return redirect_back(fallback_location: orders_route(:index),
                           alert: "Order ##{@order.id} has deliveries and cannot be cancelled.")
    else
      @order.update(status: 'Cancel')
      notice = "Order ##{@order.id} cancelled. It is now under Cancel Orders."
    end
    redirect_back(fallback_location: orders_route(:index), notice: notice)
  end

  def booking_pending
    @order.update(status: @order.status != 'Pending' ? 'Pending' : 'Clear')
    redirect_to session.delete(:redirect_url) || request.referer
  end

  def new
    session[:redirect_url] = request.referrer
    duplicate = params[:duplicate].present? && params[:id].present?
    @order = if duplicate
               duplicate_order(check_history!(order_class.find(params[:id]).tap { |source| raise ActiveRecord::RecordNotFound unless source.in_allowed_branch? }))
             else
               params[:order].present? ? order_class.new(order_params) : order_class.new
             end
    @order.branch_id ||= Current.default_branch_id if @order.has_attribute?(:branch_id)
    @item_types = ItemType.all
    # A copy opens on its own lines; the blank line a new order starts with
    # would be required, and block the save.
    @order.order_items.build unless duplicate
    @order.property_plans.build
    @suppliers = SysUser.where(user_group: %w[Supplier Both Own])
    @customers = SysUser.where(user_group: %w[Customer Both Salesman])
    @items = Item.all
    @products = pos_setting_sys_type.eql?('HousingScheme') ? bookable_plots : Product.all
    unpick_unoffered_products if duplicate
    @accounts = Account.all
    @account = current_user.user_account
  end

  def edit
    session[:redirect_url] = request.referrer
    @suppliers = SysUser.where(user_group: %w[Supplier Both Own])
    @items = Item.all
    @item_types = ItemType.all
    @customers = SysUser.where(user_group: %w[Customer Both Salesman])
    @products = pos_setting_sys_type == 'HousingScheme' ? bookable_plots(@order.order_items.first&.product_id) : Product.all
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

  def create
    @order = order_class.new(order_params)
    @pos_setting = PosSetting.first
    @order.voucher_id = order_class.next_voucher_id(@order.transaction_type)
    begin
      order_class.transaction do
        @order.save!
        @order.book_advance_in_ledger!
      end
    rescue ActiveRecord::RecordInvalid => e
      return redirect_to(request.referer || orders_route(:index), alert: e.record.errors.full_messages.to_sentence)
    end
    # The party's and the account's running balances, and cash in hand: only
    # cash in hand used to be recomputed, so the booking's ledger row and the
    # advance's payment kept whatever balance they were written with.
    queue_balance_jobs(sys_user_ids: @order.sys_user_id, account_ids: @order.account_id)
    if @pos_setting.sms_templates.present? && @pos_setting.sms_templates['new_order'].present?
      send_sms(@order.sys_user&.contact&.phone_with_comma, @pos_setting.sms_templates['new_order'], '', '')
    end

    respond_to do |format|
      if params[:commit] == 'Save with Print'
        request.format = 'pdf'
        format.pdf do
          # The browser prints it, as a voucher's Save with Print: layouts/pdf
          # keeps Chrome's date, title and URL off the page.
          @browser_print = true
          print_pdf('Order Detail', 'pdf.html', @pos_setting.sys_type != 'MobileShop' ? 'A8' : 'A4', true)
        end
      end
      # To the order list, as an edit's save goes (the FastFood biller for a
      # sale). It went back to the page New was opened from, and to the New
      # form itself when there was none, which read as the save not happening.
      format.html do
        session.delete(:redirect_url)
        redirect_to(@pos_setting.sys_type == 'FastFood' && sale_view? ? orders_route(:biller) : orders_route(:index),
                    notice: "#{@order.transaction_type} Order was successfully created.")
      end
      format.json { render :show, status: :created, location: orders_route(:show, @order) }
    end
  end

  def update
    @pos_setting = PosSetting.first
    # The party and account the order had: an edit that moves it recomputes
    # those too, or they keep the advance in their balances.
    previous_sys_user_id = @order.sys_user_id
    previous_account_id = @order.account_id
    if params[:commit] == 'Transfer'
      order_params[:remarks_attributes].each do |a|
        @order.sys_user.update(name: a.last[:body]) if a.last[:body].present?
      end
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
              render_order_invoice('Order Detail', 'pos/orders/update', layout: 'pdf.html', invoice: true)
            end
          end
        end

        queue_balance_jobs(sys_user_ids: [previous_sys_user_id, @order.sys_user_id],
                           account_ids: [previous_account_id, @order.account_id])

        if @order.transaction_type == 'Sale'
          format.html do
            redirect_to(@pos_setting.sys_type == 'FastFood' ? orders_route(:biller) : orders_route(:index),
                        notice: 'Sale order detail was successfully updated.')
          end
          if @pos_setting.sms_templates.present? && @pos_setting.sms_templates['update_order'].present?
            send_sms(@order.sys_user&.contact&.phone_with_comma, @pos_setting.sms_templates['update_order'], '', '')
          end
        else
          format.html { redirect_to orders_route(:index), notice: 'Purchase order detail was successfully updated.' }
        end
        format.json { render :show, status: :ok, location: orders_route(:show, @order) }
      else
        format.html { render :edit }
        format.json { render json: @order.errors, status: :unprocessable_entity }
      end
    end
  end

  # Delete archives the order (OrderHeader#archive!): it moves to Archived,
  # where Restore brings it back and Delete permanently removes it.
  def destroy
    refusal = archive_order(@order)
    respond_to_row_action(refusal, "Order ##{@order.id} archived. Restore it from Archived.")
  end

  def restore
    refusal = restore_order(@order)
    respond_to_row_action(refusal, "Order ##{@order.id} restored.")
  end

  def really_destroy
    refusal = purge_order(@order)
    respond_to_row_action(refusal, "Order ##{@order.id} deleted permanently.")
  end

  # The list's bulk actions on the ticked rows (crm_scaffold.js posts the ids).
  # Each order is taken on its own, under the same rules as its row's action;
  # the answer names the ids that went, so only those rows leave the table,
  # and why any others did not.
  def bulk_destroy
    bulk_order_action(order_class.within_history.in_branches(Current.allowed_branch_ids), 'archived') { |order| archive_order(order) }
  end

  def bulk_restore
    bulk_order_action(order_class.only_deleted.within_history.in_branches(Current.allowed_branch_ids), 'restored') { |order| restore_order(order) }
  end

  def bulk_really_destroy
    bulk_order_action(order_class.only_deleted.within_history.in_branches(Current.allowed_branch_ids), 'deleted permanently') { |order| purge_order(order) }
  end

  def view_history
    @start_date = Date.today.beginning_of_month
    @end_date = Date.today.end_of_month
    if params[:q].present?
      @start_date = params[:q][:created_at_gteq] if params[:q][:created_at_gteq].present?
      @end_date = params[:q][:created_at_lteq] if params[:q][:created_at_lteq].present?
      @item_id = params[:q][:item_id_eq] if params[:q][:item_id_eq].present?
      params[:q][:created_at_lteq] = params[:q][:created_at_lteq].to_date.end_of_day if params[:q][:created_at_lteq].present?
    end
    @event = %w[create update destroy]
    # Archived orders too: their archive is one of the events.
    @q = PaperTrail::Version.where(item_id: order_class.with_deleted.select(:id), item_type: order_class.name)
                            .order('created_at desc').ransack(params[:q])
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

  # Pos::SaleOrdersController, Taxi::SaleOrdersController, etc. render the
  # shared app/views/pos/orders/* templates (sale_view? picks the side).
  def _prefixes
    return super if instance_of?(Pos::OrdersController)

    (['pos/orders'] + super).uniq
  end

  # What Duplicate copies: the fields the order form shows, and on each line
  # the ones its row shows.
  ORDER_COPY_ATTRIBUTES = %w[sys_user_id branch_id transaction_type total_bill discount_price account_id
                             carriage loading with_gst comment external_comments].freeze
  ORDER_LINE_COPY_ATTRIBUTES = %w[product_id item_id quantity cost_price sale_price total_cost_price
                                  total_sale_price discount_price gst gst_amount comment
                                  transaction_type purchase_sale_type].freeze

  # ?duplicate=true&id=: a new order with the same party, account, figures and
  # lines, nothing paid yet (Paid opens at 0, so the copy saves as it is) --
  # what Duplicate does for a voucher (VoucherPersistence#duplicate_voucher).
  # Its number, status and date are the new order's own. A return line stays
  # with the order it was returned on. On a sale line the comment is the stock
  # shown beside the product (the picker writes it there), so the copy shows
  # today's stock, not the stock when the original was taken.
  def duplicate_order(source)
    copy = order_class.new(source.attributes.slice(*ORDER_COPY_ATTRIBUTES).merge('amount' => 0))
    source.order_items.reject(&:Return_type?).each do |line|
      copy.order_items.build(line.attributes.slice(*ORDER_LINE_COPY_ATTRIBUTES))
    end
    return copy unless sale_view?

    stock = { product_id: Product, item_id: Item }.to_h do |key, model|
      [key, model.where(id: copy.order_items.filter_map(&key)).pluck(:id, :stock).to_h]
    end
    copy.order_items.each do |line|
      key = line.product_id? ? :product_id : :item_id
      line.comment = stock[key][line.public_send(key)]
    end
    copy
  end

  # A copied line whose product the form does not offer -- on a housing
  # scheme, the plot the original booked -- opens unpicked, on the picker's
  # prompt. With its product still set, Rails leaves the prompt out and the
  # browser shows the first plot on the list as chosen, so the copy would book
  # a plot nobody picked.
  def unpick_unoffered_products
    offered = @products.map(&:id)
    @order.order_items.each do |line|
      next if line.product_id.nil? || offered.include?(line.product_id)

      line.product_id = nil
      line.comment = nil if sale_view?
    end
  end

  # SaleOrder or PurchaseOrder: answered by the side's controller.
  def order_class
    raise NotImplementedError, "#{self.class} serves no order side; see Pos::SaleOrdersController"
  end

  def sale_view?
    order_class == SaleOrder
  end

  # The orders the list searches. Orders List leaves out cancelled ones on both
  # sides (they are what Cancel Orders, ?q[status_eq]=Cancel, lists).
  def listed_orders
    return order_class.all if params.dig(:q, :status_eq).present?

    uncancelled_orders
  end

  # A NULL status is an open order, so it is kept explicitly -- status != Cancel
  # alone would drop it.
  def uncancelled_orders
    order_class.where(status: nil).or(order_class.where.not(status: 'Cancel'))
  end

  # A plot of this cancelled booking that another booking now holds:
  # bookable_plots offers a cancelled booking's plots to new bookings, so
  # restoring it would book the plot twice. Only housing schemes book plots.
  def rebooked_plot
    return unless sale_view? && pos_setting_sys_type == 'HousingScheme'

    held = line_class.where(sale_order_id: uncancelled_orders.where.not(id: @order.id).select(:id))
                     .where(product_id: @order.order_items.where.not(product_id: nil).select(:product_id))
    Product.find_by(id: held.select(:product_id))
  end

  def line_class
    order_class.reflect_on_association(:order_items).klass
  end

  # Both sides print the pos/orders templates (see print_pdf), named for the
  # action.
  def print_pdf_template
    "pos/orders/#{action_name}"
  end

  # A path on this side's order screens, for a controller-side redirect.
  def orders_route(action, order = nil, **params)
    url_for(controller: "/#{controller_path}", action: action, id: order&.id, only_path: true, **params)
  end

  # The old /pos/orders address: a GET goes on to the side it belongs to.
  # ?sale=true (or a sale transaction type) was the sale list; an id is an old
  # order's, and the copy kept it, so whichever side has it is the one.
  def redirect_to_order_side
    return head(:not_found) unless request.get?

    sale = if params[:id].present?
             SaleOrder.exists?(params[:id]) || SaleOrder.exists?(guid: params[:id])
           else
             params[:sale].present? || params[:transaction_type].to_s.casecmp?('sale')
           end
    target = sale ? 'pos/sale_orders' : 'pos/purchase_orders'
    redirect_to url_for(controller: "/#{target}", action: action_name, id: params[:id].presence, only_path: true,
                        **request.query_parameters.except('sale').symbolize_keys)
  end

  # An order dated before the user's history limit is refused too
  # (HistoryAccess; a signed-out customer's link has no limit).
  def set_order
    @order = order_class.find(params[:id])
    return refuse_branch_access unless @order.in_allowed_branch?

    refuse_history_access unless @order.within_history?
  end

  def set_archived_order
    @order = order_class.only_deleted.find(params[:id])
    return refuse_branch_access unless @order.in_allowed_branch?

    refuse_history_access unless @order.within_history?
  end

  # ?ids= as the bulk actions send it: an array, or one comma-joined string.
  def selected_ids
    Array(params[:ids]).flat_map { |ids| ids.to_s.split(',') }.map(&:to_i).select(&:positive?).uniq
  end

  # Each of these answers nil when done, or why not. The balances the order's
  # advance moved -- the party's, the account's -- are brought up to date now
  # and again by the jobs (QueuesBalanceJobs).
  def archive_order(order)
    return 'You cannot delete orders.' unless check_can_delete(@module_permission)

    # As Cancel: deliveries are real invoices, archived on their own screens.
    if order.delivered?
      names = order.deliveries.map { |delivery| "#{delivery.class.model_name.human.downcase} ##{delivery.id}" }
      return "Order ##{order.id} has deliveries (#{names.to_sentence}). Archive those on their own screen first."
    end

    account_ids = order.payment.map(&:account_id) << order.account_id
    order.archive!
    refresh_order_balances(order, account_ids)
    nil
  end

  def restore_order(order)
    return 'You cannot restore orders.' unless check_can_delete(@module_permission)

    rebooked = rebooked_plots(order)
    if rebooked.any?
      return "Order ##{order.id} not restored: #{rebooked.to_sentence} #{rebooked.one? ? 'was' : 'were'} " \
             'booked on another order while it was archived.'
    end

    order.restore_archived!
    refresh_order_balances(order, order.payment.map(&:account_id) << order.account_id)
    nil
  end

  # Archiving already took the order's advance off every balance, so a purge
  # moves none.
  def purge_order(order)
    return 'You cannot delete orders.' unless check_can_delete(@module_permission)

    order.purge!
    nil
  end

  def refresh_order_balances(order, account_ids)
    LedgerBook.refresh_party_balances(order.sys_user_id)
    Account.where(id: account_ids.compact.uniq).find_each(&:refresh_amount!)
    queue_balance_jobs(sys_user_ids: order.sys_user_id, account_ids: account_ids)
  end

  # The plots of an archived booking that another booking now holds -- the
  # rule #rebooked_plot applies to a cancelled one. An archived booking's
  # plot is free (Product.on_order_lines), so it can be booked again
  # meanwhile; restoring the first would then book it twice. One archived
  # while cancelled comes back cancelled, holding no plot.
  def rebooked_plots(order)
    return [] unless sale_view? && pos_setting_sys_type == 'HousingScheme' && !order.Cancel?

    held = line_class.where(sale_order_id: uncancelled_orders.where.not(id: order.id).select(:id))
                     .where(product_id: order.order_items.where.not(product_id: nil).select(:product_id))
    Product.where(id: held.select(:product_id)).map(&:title)
  end

  # A row action's answer: the row leaves the list (pos/orders/<action>.js.erb)
  # or stays with the reason it did not go.
  def respond_to_row_action(refusal, notice)
    @model_object = refusal ? nil : @order
    respond_to do |format|
      format.html do
        redirect_back fallback_location: orders_route(:index), **(refusal ? { alert: refusal } : { notice: notice })
      end
      format.js do
        flash.now[refusal ? :alert : :notice] = refusal || notice
        render layout: false
      end
      format.json { refusal ? render(json: { error: refusal }, status: :unprocessable_entity) : head(:no_content) }
    end
  end

  def bulk_order_action(scope, done_word)
    done = []
    refusals = []
    scope.where(id: selected_ids).find_each do |order|
      refusal = begin
        yield order
      rescue ActiveRecord::ActiveRecordError => e
        Rails.logger.error("[orders bulk] #{done_word} ##{order.id}: #{e.class}: #{e.message}")
        "Order ##{order.id} could not be #{done_word}."
      end
      refusal ? refusals << refusal : done << order.id
    end

    message = [("#{done.size} #{'order'.pluralize(done.size)} #{done_word}." if done.any?), *refusals].compact.join(' ')
    render json: { status: done.any? ? 'ok' : 'error', ids: done, refused: refusals.size,
                   message: message.presence || 'Nothing was selected.' }
  end

  # Any of these asks #show for a PDF (?receivable rides on the order's QR link).
  ORDER_PDF_PARAMS = %i[pdf reciept page_size purchase_submit sale_submit with_gst receivable].freeze

  def order_detail_page?
    request.format.html? && ORDER_PDF_PARAMS.none? { |key| params[key].present? } &&
      (current_user.present? rescue false)
  end

  def load_counter_users
    @user_types = UserType.all
    @users = SysUser.where(user_group: %w[Customer Salesman])
    @user_list = @user_types.to_h { |user_type| [user_type.id, @users.where(user_type_id: user_type.id)] }
    @user_active = {}
  end

  def load_report_period
    @created_at_gteq = DateTime.current.beginning_of_month
    @created_at_lteq = DateTime.now
    return unless params[:q].present?

    @created_at_gteq = params[:q][:created_at_gteq] if params[:q][:created_at_gteq].present?
    @created_at_lteq = params[:q][:created_at_lteq] if params[:q][:created_at_lteq].present?
    params[:q][:created_at_lteq] = params[:q][:created_at_lteq].to_date.end_of_day if params[:q][:created_at_lteq].present?
  end

  # The items summary (#index's ?items_pdf=; #show and #booking_print take
  # sale_submit / purchase_submit): this side's order lines in the period, per
  # product, narrowed to the search's Product filter when one is set. With
  # order_ids (the list's ticked rows), those orders' lines whatever their date.
  # The search's Product and Line Item filters, either form (_eq / _in), keep
  # the summary to their lines (LineSearch); it used to read only
  # order_items_product_id_in.
  def load_product_report(order_ids: nil)
    product_figures(@products, order_ids: order_ids, search: LineSearch.new(params[:q], :order_items))
  end

  def product_figures(product_id, order_ids: nil, search: nil)
    total_col = sale_view? ? :total_sale_price : :total_cost_price
    rate_col  = sale_view? ? :sale_price : :cost_price
    lines = line_class.joins(:product).where(product_id: product_id)
    lines = search.narrow_lines(lines) if search
    lines = if order_ids.present?
              lines.where(order_class.reflect_on_association(:order_items).foreign_key => order_ids)
            else
              lines.where(created_at: @created_at_gteq.to_date.beginning_of_day..@created_at_lteq.to_date.end_of_day)
            end
    @products_sale       = lines.group(:title).sum(total_col)
    @products_sale_total = lines.sum(total_col)
    sold = lines.where(transaction_type: sale_view? ? 'Sale' : 'Purchase')
    @products_count      = sold.group(:title).sum(:quantity)
    # [product, rate, quantity, total, gst %, gst amount]: one row per product,
    # price and GST rate, so a product sold at two prices shows each
    # (pos/orders/_index.pdf). Total is before GST, as the order's own PDF.
    t = line_class.quoted_table_name
    @products_rates = sold.group('products.title', "#{t}.#{rate_col}", "#{t}.gst")
                          .order('products.title', "#{t}.#{rate_col}", "#{t}.gst")
                          .pluck('products.title', "#{t}.#{rate_col}", Arel.sql("SUM(#{t}.quantity)"),
                                 Arel.sql("SUM(#{t}.#{total_col})"), "#{t}.gst", Arel.sql("SUM(#{t}.gst_amount)"))
    @summary_order_ids = order_ids
  end

  def load_order_list
    @q = order_class.ransack(params[:q])
    @accounts = Account.all
    @q.sorts = 'id desc' if @q.result.count.positive? && @q.sorts.empty?
    @orders = @q.result.page(params[:page])
    @suppliers = SysUser.where(user_group: %w[Supplier Both Own])
    @customers = SysUser.where(user_group: %w[Customer Supplier Both Salesman])
  end

  # A housing scheme books a plot once: the products on no order line, those
  # whose order was cancelled, and the one this order already holds.
  def bookable_plots(held_product_id = nil)
    free = Product.where.not(id: Product.on_order_lines.select(:id))
    free = free.or(Product.where(id: held_product_id)) if held_product_id
    (free.to_a + Product.on_order_lines(status: 'Cancel').to_a).uniq.sort_by(&:id)
  end

  def pdf_margins
    { margin_top: @pos_setting&.pdf_margin_top.to_f, margin_right: @pos_setting&.pdf_margin_right.to_f,
      margin_bottom: @pos_setting&.pdf_margin_bottom.to_f, margin_left: @pos_setting&.pdf_margin_left.to_f }
  end

  # An order's printed invoice, rendered as a voucher's is
  # (VoucherPersistence#render_voucher_invoice, VoucherListReports#
  # render_voucher_bulk_invoices), so the two pages match: margins under the
  # keys wicked_pdf reads, and no page-number footer. print_pdf and
  # pdf_margins name them margin_top etc., which wicked_pdf ignores.
  #
  # invoice: an invoice (Print invoice, an edit's Save with Print, the list's
  # Export PDF) is zoomed and framed to the browser's Save with Print page
  # (BrowserMatchedInvoicePdf). The Download report's two PDFs (#index
  # ?list_pdf= / ?items_pdf=) print through it too, on PosSetting's margins.
  def render_order_invoice(name, template, layout:, page_size: 'A4', orientation: 'Portrait', invoice: false)
    as_html = params[:debug].present?
    @pdf_zoom = BrowserMatchedInvoicePdf::ZOOM if invoice && !as_html
    margin = if invoice
               browser_matched_pdf_margins(page_size)
             else
               { top: @pos_setting&.pdf_margin_top.to_f, bottom: @pos_setting&.pdf_margin_bottom.to_f,
                 left: @pos_setting&.pdf_margin_left.to_f, right: @pos_setting&.pdf_margin_right.to_f }
             end
    request.format = 'pdf'
    respond_to do |format|
      format.pdf do
        render pdf: name, template: template, layout: layout, page_size: page_size, orientation: orientation,
               margin: margin, encoding: 'UTF-8', show_as_html: as_html
      end
    end
  end

  def download_orders_csv_file
    show_code = order_class.codes_in_use?
    headers = ['#', *('Code' if show_code), 'Customers', 'Plots', 'Total bill', 'GST', 'Bill incl. GST', 'Received',
               'Remaining', 'Discount', 'Date', 'Summary']

    # Total bill is before GST; Bill incl. GST is the order's total_bill, which
    # includes it (OrderHeader#gst_total). Plots is the last line's product: of
    # the searched lines with a Product / Line Item search.
    search = @order_line_search || LineSearch.new(nil, :order_items)
    rows = @q.result.map do |order|
      sys_user = order.sys_user
      customer = sys_user&.father.present? ? "#{sys_user.name} #{sys_user.suffix} #{sys_user.father}" : sys_user&.name.to_s
      received = order.amount.to_i + order.delivered_amount.to_i
      gst = order.gst_total.round(2)
      ["#{order.voucher_id}##{order.id}", *(order.code.to_s if show_code), customer, search.lines(order.order_items).last&.product&.title,
       (order.total_bill.to_f - gst).round(2), gst, order.total_bill.to_f.round(2),
       received, order.total_bill.to_f.round(2) - received, order.delivered_discount.round(2),
       order.created_at ? order.created_at.strftime('%d/%b/%y,%I:%M') : '-', order.comment]
    end

    gst_column = headers.index('GST')
    gst_total = rows.sum { |row| row[gst_column] }.round(2)
    csv_data = CSV.generate(headers: true) do |csv|
      csv << headers
      rows.each { |row| csv << row }
      csv << ['', *('' if show_code), 'Total:', '', (@order_total_bill_count.to_f - gst_total).round(2), gst_total, @order_total_bill_count.to_f.round(2),
              @order_total_received_count.to_f.round(2), (@order_total_bill_count - @order_total_received_count).to_f.round(2),
              @order_discount_count.to_f.round(2), '', '']
    end

    send_data csv_data, filename: "Orders--#{Date.today}.csv", disposition: :attachment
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
      :branch_id,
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
