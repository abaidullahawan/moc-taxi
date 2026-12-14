# Purchase orders: the purchase side of the order screens. Everything is in
# Pos::OrdersController; this names the table.
class Pos::PurchaseOrdersController < Pos::OrdersController
  private

  def order_class
    PurchaseOrder
  end
end
