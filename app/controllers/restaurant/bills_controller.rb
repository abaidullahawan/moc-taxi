# frozen_string_literal: true

module Restaurant
  # The customer's receipt. Billing itself is the order screen's Pay
  # (OrdersController#pay); the old bill page's address opens it.
  class BillsController < BaseController
    before_action :set_order

    def new
      redirect_to restaurant_order_path(@order, pay: 1)
    end

    # The customer's receipt, on the thermal layout. ?print=1 (straight after
    # billing) prints at once; ?embed=1 is that print from inside the till's
    # page (shared/_printed), which stays where it is.
    def show
      raise Restaurant::Error, "Order #{@order.display_number} has not been billed" unless @order.billed?

      @sale = @order.sale
      # The KOT sent when the bill was paid, printed after the receipt.
      @kitchen_ticket = @order.kitchen_tickets.includes(items: :product).find_by(id: params[:kot]) if params[:kot].present?
      render layout: 'restaurant_print'
    end

    # The slip: the bill before payment, from the order as it stands -- for
    # the customer to check, or to go out with a delivery that is paid on the
    # door. On the thermal layout like the receipt (its paper and copies);
    # ?preview=1 is the till's preview dialog, which prints it from there. A
    # paid order has its receipt instead.
    def slip
      return redirect_to receipt_restaurant_order_path(@order) if @order.billed?
      raise Restaurant::Error, "Order #{@order.display_number} is cancelled" if @order.cancelled?

      # A cash-on-delivery order's Send to kitchen: its KOT, printed after the
      # slip the rider takes (shared/_printed).
      @kitchen_ticket = @order.kitchen_tickets.includes(items: :product).find_by(id: params[:kot]) if params[:kot].present?
      render layout: 'restaurant_print'
    end

    private

    def set_order
      @order = Order.includes(items: :product).find(params[:id])
    end
  end
end
