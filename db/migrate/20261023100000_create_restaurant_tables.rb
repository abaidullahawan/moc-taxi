# Restaurant module (Restaurant::*): the floor, its orders and the kitchen.
#
#   restaurant_dining_areas    Hall, Family, Rooftop ... with the service charge
#                              an order opened there starts with
#   restaurant_tables          a table in an area, with its default discount
#   restaurant_orders          an order at a table (or a takeaway / delivery one
#                              with no table) until it is billed into a Sale
#   restaurant_order_items     its lines, priced when added (unit_price), and
#                              where each stands in the kitchen
#   restaurant_kitchen_tickets one KOT: the lines sent to the kitchen together
#
# One open order per table is enforced by the database: open_table_id is
# table_id while the order is open (status 0) and NULL otherwise, and is unique.
#
# Tenant database tables. Tenant schemas differ, so every step is guarded on
# its own (MySQL does not roll DDL back; a half-run must finish on a retry).
class CreateRestaurantTables < ActiveRecord::Migration[7.1]
  TABLE_OPTIONS = { charset: 'utf8mb4', collation: 'utf8mb4_unicode_ci' }.freeze
  MONEY = { precision: 15, scale: 2, default: 0, null: false }.freeze

  COLUMNS = {
    restaurant_dining_areas: [
      [:name, :string, { null: false }],
      [:service_charge_type, :integer, { default: 0, null: false }],
      [:service_charge_value, :decimal, MONEY],
      [:sort_order, :integer, { default: 0, null: false }],
      [:active, :boolean, { default: true, null: false }]
    ],
    restaurant_tables: [
      [:dining_area_id, :bigint, { null: false }],
      [:name, :string, { null: false }],
      [:seats, :integer],
      [:discount_type, :integer, { default: 0, null: false }],
      [:discount_value, :decimal, MONEY],
      [:sort_order, :integer, { default: 0, null: false }],
      [:active, :boolean, { default: true, null: false }]
    ],
    restaurant_orders: [
      [:table_id, :bigint],
      [:order_type, :integer, { default: 0, null: false }],
      [:status, :integer, { default: 0, null: false }],
      [:sys_user_id, :integer],
      [:staff_id, :bigint],
      [:business_date, :date, { null: false }],
      [:daily_number, :integer, { null: false }],
      [:service_charge_type, :integer, { default: 0, null: false }],
      [:service_charge_value, :decimal, MONEY],
      [:discount_type, :integer, { default: 0, null: false }],
      [:discount_value, :decimal, MONEY],
      [:notes, :text],
      [:opened_at, :datetime, { null: false }],
      [:closed_at, :datetime],
      [:sale_id, :bigint],
      [:merged_into_id, :bigint],
      [:cancel_reason, :string],
      [:opened_by_id, :integer],
      [:closed_by_id, :integer]
    ],
    restaurant_order_items: [
      [:order_id, :bigint, { null: false }],
      [:product_id, :integer, { null: false }],
      [:quantity, :decimal, { precision: 15, scale: 3, null: false }],
      [:unit_price, :decimal, MONEY],
      [:note, :string],
      [:kitchen_status, :integer, { default: 0, null: false }],
      [:kitchen_ticket_id, :bigint],
      [:void_reason, :string],
      [:voided_by_id, :integer],
      [:voided_at, :datetime],
      [:added_by_id, :integer]
    ],
    restaurant_kitchen_tickets: [
      [:order_id, :bigint, { null: false }],
      [:number, :integer, { null: false }],
      [:printed_at, :datetime],
      [:printed_by_id, :integer]
    ]
  }.freeze

  INDEXES = {
    restaurant_dining_areas: [],
    restaurant_tables: [:dining_area_id],
    restaurant_orders: [:table_id, :status, :sale_id, :sys_user_id, :staff_id],
    restaurant_order_items: [:order_id, :product_id, :kitchen_ticket_id, :kitchen_status],
    restaurant_kitchen_tickets: [:order_id]
  }.freeze

  UNIQUE_INDEXES = {
    restaurant_orders: [%i[business_date daily_number], [:open_table_id]],
    restaurant_kitchen_tickets: [%i[order_id number]]
  }.freeze

  def up
    COLUMNS.each do |table, columns|
      unless table_exists?(table)
        create_table(table, **TABLE_OPTIONS) do |t|
          columns.each { |name, type, options| t.column name, type, **(options || {}) }
          t.timestamps
        end
      end
      # A half-run table gets whatever it is missing.
      columns.each do |name, type, options|
        add_column table, name, type, **(options || {}) unless column_exists?(table, name)
      end
    end

    unless column_exists?(:restaurant_orders, :open_table_id)
      add_column :restaurant_orders, :open_table_id, :virtual, type: :bigint,
                 as: '(CASE WHEN `status` = 0 THEN `table_id` END)', stored: true
    end

    INDEXES.each do |table, columns|
      columns.each { |column| add_index table, column unless index_exists?(table, column) }
    end
    UNIQUE_INDEXES.each do |table, column_sets|
      column_sets.each do |columns|
        add_index table, columns, unique: true unless index_exists?(table, columns, unique: true)
      end
    end
  end

  def down
    COLUMNS.each_key { |table| drop_table table if table_exists?(table) }
  end
end
