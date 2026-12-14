# How a delivery order is paid: cash on delivery (the rider collects it) or
# in advance (paid before the rider leaves). Nil on dine-in and takeaway.
#
# Tenant database tables. Guarded, as AddDeliveryDetailsToRestaurantOrders is:
# a tenant without the restaurant tables is left alone.
class AddDeliveryPaymentToRestaurantOrders < ActiveRecord::Migration[7.1]
  def up
    return unless table_exists?(:restaurant_orders)
    return if column_exists?(:restaurant_orders, :delivery_payment)

    add_column :restaurant_orders, :delivery_payment, :integer
  end

  def down
    return unless table_exists?(:restaurant_orders)

    remove_column :restaurant_orders, :delivery_payment if column_exists?(:restaurant_orders, :delivery_payment)
  end
end
