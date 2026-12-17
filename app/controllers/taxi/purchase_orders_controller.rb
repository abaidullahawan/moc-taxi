# frozen_string_literal: true

module Taxi
  # Purchase orders: /taxi/purchase_orders — shares Pos::OrdersController and pos/orders views.
  class PurchaseOrdersController < Pos::OrdersController
    private

    def order_class
      PurchaseOrder
    end
  end
end