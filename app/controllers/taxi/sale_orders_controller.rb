# frozen_string_literal: true

module Taxi
  # Sale orders: /taxi/sale_orders — shares Pos::OrdersController and pos/orders views.
  class SaleOrdersController < Pos::OrdersController
    private

    def order_class
      SaleOrder
    end
  end
end