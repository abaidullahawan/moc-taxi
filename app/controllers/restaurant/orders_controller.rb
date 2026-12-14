# frozen_string_literal: true

module Restaurant
  # The order screen (the till): one screen for a dine-in, takeaway or delivery
  # order, new or open. A new order is not saved until its cart is first sent
  # (#create) -- held, sent to the kitchen or paid -- so walking away from the
  # screen leaves nothing behind and no table looks busy for nothing.
  #
  # The cart carries everything: its lines, the waiter / rider, customer and
  # notes, and (Pay) the payment. Each step is a Restaurant:: service; this
  # passes the request on and says where to go next (#after_cart): a table's
  # order back to the floor, a counter order to a fresh cart for the next
  # customer, with its KOT or receipt printing on the way (shared/_printed).
  class OrdersController < BaseController
    include QueuesBalanceJobs

    COUNTER_TYPES = %w[takeaway delivery].freeze

    before_action :set_order, only: %i[show update items send_to_kitchen transfer cancel]
    before_action :require_can_create, only: %i[new create items send_to_kitchen]
    before_action :require_can_update, only: %i[update transfer]

    # A new order: the sidebar's Order (takeaway), the floor's New delivery, or
    # a free table on the floor (dine in there). A table that has an order
    # already goes to that order.
    def new
      table = Table.active.find_by(id: params[:table_id]) if params[:table_id].present?
      return redirect_to restaurant_order_path(table.open_order) if table&.open_order

      @order = Order.new(table: table, status: 'open',
                         order_type: table ? 'dine_in' : counter_type(params[:order_type]))
      @order.take_table_charges(table) if table
      # Shown in the delivery fields even while the cart is a takeaway, so
      # switching it to delivery charges it.
      @order.delivery_charge = restaurant_settings.delivery_charge
      load_screen
      render :show
    end

    # The first send of a new order's cart: the order is opened and its lines
    # added together, so a refusal leaves nothing behind.
    def create
      lines = line_params
      if lines.none? { |line| line[:quantity].to_d.positive? }
        return redirect_back fallback_location: new_restaurant_order_path, alert: 'Add something to the order first.'
      end

      order = ApplicationRecord.transaction do
        opened = OpenOrder.call(table: dine_in_table, order_type: params[:order_type], user: current_user)
        opened.update!(detail_params)
        DeliveryCustomer.call(order: opened, name: delivery_name)
        AddItems.call(order: opened, lines: lines, user: current_user)
        opened
      end
      # Not the walk-in customer the cart preselects: that one is everybody.
      send_template_sms('new_order', order.customer) unless order.customer == BillOrder.walk_in_customer
      after_cart(order)
    end

    def show
      load_screen
    end
    # The order's waiter, customer and notes on their own.
    def update
      @order.update!(params.require(:restaurant_order).permit(:staff_id, :sys_user_id, :notes))
      redirect_to restaurant_order_path(@order), notice: 'Order details saved.'
    end

    # The cart of an open order: its details, new lines and changes to unsent
    # ones (AddItems), then Hold, Send to kitchen or Pay (#after_cart).
    def items
      ApplicationRecord.transaction do
        if params[:details].present?
          @order.update!(detail_params)
          DeliveryCustomer.call(order: @order, name: delivery_name)
        end
        AddItems.call(order: @order, lines: line_params, user: current_user)
      end
      after_cart(@order)
    end

    def send_to_kitchen
      send_and_leave(@order)
    end

    # GET customers?phone=0300 12 | customers?name=ali: the saved customers
    # whose number (or name) holds what the delivery's phone (or name) field
    # has so far (DeliveryCustomer), for the till to offer as the cashier
    # types. exact: the number is the whole of theirs.
    def customers
      return render(json: customers_named(params[:name])) if params.key?(:name)

      phone = params[:phone].to_s
      # 0302 is 302 without its 0: four digits typed are enough to look.
      return render(json: []) if DeliveryCustomer.national_number(phone).length < 3

      contacts = DeliveryCustomer.contacts_with_phone(phone, partial: true).includes(:contactable).limit(20).to_a
      found = contacts.uniq(&:contactable_id).first(6).filter_map do |contact|
        customer = contact.contactable or next
        { id: customer.id, name: customer.name.to_s, group: customer.user_group,
          phone: contact.phone_with_comma, address: contact.address.to_s,
          exact: DeliveryCustomer.same_number?(contact, phone) }
      end
      render json: found.sort_by { |customer| customer[:exact] ? 0 : 1 }
    end

    def transfer
      to_table = Table.find(params.require(:table_id))
      order = TransferOrder.call(order: @order, to_table: to_table, user: current_user)
      notice = order == @order ? "Moved to #{to_table.name}." : "Merged into order #{order.display_number}."
      redirect_to restaurant_order_path(order), notice: notice
    end

    def cancel
      CancelOrder.call(order: @order, user: current_user, reason: params[:reason], allowed: can_void?)
      redirect_to restaurant_root_path, notice: "Order #{@order.display_number} cancelled."
    end

    def void_item
      item = OrderItem.find(params[:id])
      VoidItem.call(item: item, user: current_user, reason: params[:reason], allowed: can_void?)
      redirect_to restaurant_order_path(item.order), notice: "#{item.product.title} taken off the order."
    end

    private

    def after_cart(order)
      return pay(order) if params[:pay].present?
      return send_and_leave(order) if params[:send].present?
      # Slip: the cart saved, then the order with its slip's preview open.
      return redirect_to restaurant_order_path(order, slip: 1) if params[:slip].present?

      redirect_to next_screen(order), notice: "Order #{order.display_number} held."
    end

    # Its KOT prints on the next screen (shared/_printed).
    def send_and_leave(order)
      ticket = SendToKitchen.call(order: order, user: current_user)
      return redirect_to restaurant_order_path(order), alert: 'Nothing new to send to the kitchen.' unless ticket

      redirect_to next_screen(order, print_kot: ticket.id)
    end

    # Bills the order (BillOrder). Whatever the kitchen has not had yet goes to
    # it now, and its KOT prints with the receipt in one go -- not part of the
    # billing transaction: the sale stands whatever happens to the ticket. A
    # refusal (no account, a credit limit) comes back to the order with the
    # payment open again; its lines are already saved.
    def pay(order)
      sale = BillOrder.call(order: order, user: current_user, account: Account.find_by(id: params[:account_id]),
                            paid: params[:paid], discount_type: params[:discount_type],
                            discount_value: params[:discount_value])
      queue_balance_jobs(sys_user_ids: [sale.sys_user_id], account_ids: [sale.account_id])
      send_template_sms('new_invoice', sale.sys_user) if sale.amount.to_f.positive?
      ticket = SendToKitchen.call(order: order, user: current_user)
      redirect_to next_screen(order, print_receipt: order.id, tendered: params[:paid].presence, kot: ticket&.id)
    rescue Restaurant::Error, ActiveRecord::RecordInvalid => e
      reason = e.is_a?(ActiveRecord::RecordInvalid) ? e.record&.errors&.full_messages&.to_sentence.presence : nil
      redirect_to restaurant_order_path(order, pay: 1), alert: "The bill was not saved: #{reason || e.message}"
    end

    # A table's order goes back to the floor; a counter order to a new cart.
    def next_screen(order, **print)
      order.table_id ? restaurant_root_path(print) : new_restaurant_order_path(print)
    end

    def counter_type(type)
      COUNTER_TYPES.include?(type.to_s) ? type.to_s : 'takeaway'
    end

    # The table a new order's cart names, when it is a dine-in one. A table
    # left over from switching to takeaway is not one.
    def dine_in_table
      return if params[:table_id].blank?
      return unless params[:order_type].blank? || params[:order_type] == 'dine_in'

      Table.find_by(id: params[:table_id])
    end

    def load_screen
      menu = Product.where(product_type: [nil, Product.product_types[:product]])
      @category_counts = menu.group(:product_category_id).count
      @menu_total = @category_counts.values.sum
      @categories = ProductCategory.where(id: @category_counts.keys).order(:title).to_a
      @tables = Table.active.ordered.includes(:dining_area, :open_order).to_a
      @open_orders = Order.open.includes(:items, :table).sort_by(&:opened_at)
      @staffs = Staff.order(:id).to_a
      @customers = SysUser.where(user_group: %w[Customer Both]).order(:name).to_a
      @walk_in_customer = BillOrder.walk_in_customer
      @accounts = Account.order(:title).to_a
      # Payment opens on an account, never "Select the account": the
      # cashier's own, else the cash one, else the first.
      @account_id = current_user&.user_account.presence ||
                    @accounts.find { |account| account.title.to_s.match?(/cash/i) }&.id || @accounts.first&.id
    end

    def set_order
      @order = Order.includes(items: { product: { profile_image_attachment: :blob } }).find(params[:id])
    end

    # details[...]: the cart's waiter / rider, customer, notes, service charge
    # (Pay) and, for a delivery, its phone, address, delivery charge and
    # payment -- cash on delivery or advance (when the tenant has those columns).
    def detail_params
      fields = %i[staff_id sys_user_id notes service_charge_type service_charge_value]
      fields += %i[delivery_phone delivery_address] if Order.delivery_details?
      fields << :delivery_payment if Order.delivery_payment_column?
      fields << :delivery_charge if Order.delivery_charge_column?
      permitted = params.fetch(:details, {}).permit(*fields)
      permitted.delete(:delivery_payment) unless Order::DELIVERY_PAYMENTS.key?(permitted[:delivery_payment].to_s)
      settle_service_charge(permitted)
      permitted
    end

    # A service charge the order can take: blank is none, below 0 is 0, a
    # percentage at most 100 -- so a slip of the cashier's never refuses the cart.
    def settle_service_charge(permitted)
      unless Order.service_charge_types.key?(permitted[:service_charge_type].to_s)
        permitted.delete(:service_charge_type)
      end
      return unless permitted.key?(:service_charge_value)

      value = [permitted[:service_charge_value].to_s.to_d, 0.to_d].max
      percent = (permitted[:service_charge_type] || @order&.service_charge_type).to_s == 'percent'
      permitted[:service_charge_value] = percent ? [value, 100.to_d].min : value
    end

    def customers_named(name)
      DeliveryCustomer.customers_named(name).map do |customer|
        { id: customer.id, name: customer.name.to_s, group: customer.user_group,
          phone: customer.contact&.phone_with_comma.to_s, address: customer.contact&.address.to_s, exact: false }
      end
    end

    # details[customer_name]: a delivery's customer, named on the customer
    # (SysUser), not the order (DeliveryCustomer).
    def delivery_name
      params.dig(:details, :customer_name).to_s
    end

    # lines[key][id | product_id], lines[key][quantity], lines[key][note]: one
    # key per cart line (see orders/show).
    def line_params
      lines = params[:lines]
      return [] unless lines.respond_to?(:values)

      lines.values.map { |line| line.permit(:id, :product_id, :quantity, :note).to_h }
    end
  end
end
