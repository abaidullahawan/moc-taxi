# Restaurant check-in: the restaurant opened and closed (Restaurant::Opening).
#
#   restaurant_openings   one per Open restaurant ... Close restaurant. Its
#                         business_date is the day it opened: an order taken
#                         after midnight before closing counts on that day.
#   restaurant_orders.opening_id
#                         the opening an order was taken in
#
# One opening at a time is enforced by the database: open_flag is 1 while an
# opening has no closed_at and NULL after, and is unique.
#
# Tenant database tables. Guarded step by step, as CreateRestaurantTables is.
class CreateRestaurantOpenings < ActiveRecord::Migration[7.1]
  def up
    return unless table_exists?(:restaurant_orders)

    unless table_exists?(:restaurant_openings)
      create_table :restaurant_openings, charset: 'utf8mb4', collation: 'utf8mb4_unicode_ci' do |t|
        t.date :business_date, null: false
        t.datetime :opened_at, null: false
        t.datetime :closed_at
        t.integer :opened_by_id
        t.integer :closed_by_id
        t.boolean :auto_opened, default: false, null: false
        t.timestamps
      end
    end
    unless column_exists?(:restaurant_openings, :open_flag)
      add_column :restaurant_openings, :open_flag, :virtual, type: :integer,
                 as: '(CASE WHEN `closed_at` IS NULL THEN 1 END)', stored: true
    end
    add_index :restaurant_openings, :open_flag, unique: true unless index_exists?(:restaurant_openings, :open_flag)
    add_index :restaurant_openings, :business_date unless index_exists?(:restaurant_openings, :business_date)

    add_column :restaurant_orders, :opening_id, :bigint unless column_exists?(:restaurant_orders, :opening_id)
    add_index :restaurant_orders, :opening_id unless index_exists?(:restaurant_orders, :opening_id)
  end

  def down
    remove_index :restaurant_orders, :opening_id if index_exists?(:restaurant_orders, :opening_id)
    remove_column :restaurant_orders, :opening_id if column_exists?(:restaurant_orders, :opening_id)
    drop_table :restaurant_openings if table_exists?(:restaurant_openings)
  end
end
