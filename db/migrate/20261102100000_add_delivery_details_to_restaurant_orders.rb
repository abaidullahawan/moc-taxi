# A delivery order's phone number and address, printed on its receipt and KOT.
#
# Tenant database tables. Guarded per column, as CreateRestaurantTables is: a
# tenant without the restaurant tables is left alone, and a half-run finishes
# on a retry (MySQL does not roll DDL back).
class AddDeliveryDetailsToRestaurantOrders < ActiveRecord::Migration[7.1]
  COLUMNS = [
    [:delivery_phone, :string, { limit: 30 }],
    [:delivery_address, :text, {}]
  ].freeze

  def up
    return unless table_exists?(:restaurant_orders)

    COLUMNS.each do |name, type, options|
      add_column :restaurant_orders, name, type, **options unless column_exists?(:restaurant_orders, name)
    end
  end

  def down
    return unless table_exists?(:restaurant_orders)

    COLUMNS.each do |name, _type, _options|
      remove_column :restaurant_orders, name if column_exists?(:restaurant_orders, name)
    end
  end
end
