# What a delivery order charges for delivering it, on top of the food (its
# default is Restaurant settings' delivery charge; the till can change it per
# order). Zero on dine-in and takeaway. Billed into the sale's carriage.
#
# Tenant database tables. Guarded, as AddDeliveryPaymentToRestaurantOrders is:
# a tenant without the restaurant tables is left alone.
class AddDeliveryChargeToRestaurantOrders < ActiveRecord::Migration[7.1]
  def up
    return unless table_exists?(:restaurant_orders)
    return if column_exists?(:restaurant_orders, :delivery_charge)

    add_column :restaurant_orders, :delivery_charge, :decimal, precision: 15, scale: 2, default: 0, null: false
  end

  def down
    return unless table_exists?(:restaurant_orders)

    remove_column :restaurant_orders, :delivery_charge if column_exists?(:restaurant_orders, :delivery_charge)
  end
end
