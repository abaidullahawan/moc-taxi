# Sale orders (bookings): the sale side of the order screens. Everything is in
# Pos::OrdersController; this names the table.
class Pos::SaleOrdersController < Pos::OrdersController
  private

  def order_class
    SaleOrder
  end
end
