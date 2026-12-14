# Splits `orders` / `order_items` into sale_orders / sale_order_items and
# purchase_orders / purchase_order_items, the way purchase_sale_details was
# split into sales and purchases. The screens and the flow stay the same: the
# new tables keep the old columns (transaction_type included, restricted to one
# side), and the rows are copied in by OrderSplit::Backfill with their ids, so
# every printed booking number and every invoice's order_id stays right.
#
# Each side's ids start above the legacy ones, so an order made after this
# migration can never take an id a copied order needs. The headroom covers
# orders the old code could still write while the release is going out.
#
# Invoices keep `order_id`: a sale only ever names a sale order and a purchase a
# purchase order, so the column is unambiguous. ledger_books and property_plans
# can name either side, so they get a column per side.
#
# Every step is guarded on its own: tenant schemas differ, and MySQL does not
# roll DDL back, so a half-applied run has to be able to finish on a retry.
class SplitOrdersIntoSaleAndPurchaseOrders < ActiveRecord::Migration[7.1]
  HEADROOM = 100

  def up
    %w[sale_orders purchase_orders].each do |table|
      create_order_table(table) unless table_exists?(table)
    end
    { 'sale_order_items' => :sale_order_id, 'purchase_order_items' => :purchase_order_id }.each do |table, fk|
      create_order_item_table(table, fk) unless table_exists?(table)
    end

    start_ids_above_legacy(%w[sale_orders purchase_orders], 'orders')
    start_ids_above_legacy(%w[sale_order_items purchase_order_items], 'order_items')

    %w[ledger_books property_plans].each do |table|
      next unless table_exists?(table)

      %i[sale_order_id purchase_order_id].each do |column|
        add_column table, column, :bigint unless column_exists?(table, column)
        add_index table, column unless index_exists?(table, column)
      end
    end
  end

  def down
    %w[ledger_books property_plans].each do |table|
      next unless table_exists?(table)

      %i[sale_order_id purchase_order_id].each do |column|
        remove_column table, column if column_exists?(table, column)
      end
    end
    %w[sale_order_items purchase_order_items sale_orders purchase_orders].each do |table|
      drop_table table if table_exists?(table)
    end
  end

  private

  def create_order_table(table)
    create_table table do |t|
      t.bigint :sys_user_id
      t.integer :transaction_type
      t.float :total_bill
      t.float :amount
      t.float :discount_price
      t.integer :status
      t.text :comment
      t.integer :voucher_id
      t.bigint :account_id
      t.float :carriage
      t.float :loading
      t.datetime :created_at, precision: nil, null: false
      t.datetime :updated_at, precision: nil, null: false
      t.integer :with_gst
      t.text :bank_detail
      t.integer :payment_method
      t.text :payment_detail
      t.string :guid
      t.text :external_comments
      t.string :form_no
      t.string :code
      t.datetime :deleted_at, precision: nil
      t.bigint :legacy_order_id
      t.index :sys_user_id
      t.index :account_id
      t.index :guid
      t.index :deleted_at
      t.index :legacy_order_id
    end
  end

  def create_order_item_table(table, fk)
    create_table table do |t|
      t.bigint fk
      t.bigint :product_id
      t.bigint :item_id
      t.float :quantity
      t.float :cost_price
      t.float :sale_price
      t.float :total_cost_price
      t.float :total_sale_price
      t.integer :status
      t.text :comment
      t.integer :transaction_type
      t.float :discount_price
      t.integer :purchase_sale_type
      t.datetime :expiry_date, precision: nil
      t.datetime :created_at, precision: nil, null: false
      t.datetime :updated_at, precision: nil, null: false
      t.float :marla
      t.float :square_feet
      t.decimal :gst, precision: 15, scale: 2
      t.decimal :gst_amount, precision: 15, scale: 2
      t.float :extra_expence
      t.string :marka
      t.string :vehicle_no
      t.string :builty_no
      t.string :challan_no
      t.string :code
      t.date :inward_date
      t.bigint :legacy_order_item_id
      t.index fk
      t.index :product_id
      t.index :item_id
      t.index :legacy_order_item_id
    end
  end

  # Next id on each new table: past every id the legacy table has handed out
  # (its AUTO_INCREMENT, which deleted rows have also used up), plus headroom.
  # Only ever raised, so a re-run cannot move a table back.
  def start_ids_above_legacy(tables, legacy)
    return unless table_exists?(legacy)

    legacy_next = [next_auto_increment(legacy), select_value("SELECT COALESCE(MAX(id), 0) + 1 FROM #{legacy}").to_i].max
    tables.each do |table|
      next unless table_exists?(table)

      target = legacy_next + HEADROOM
      execute("ALTER TABLE #{table} AUTO_INCREMENT = #{target}") if next_auto_increment(table) < target
    end
  end

  # MySQL 8 serves information_schema table stats from a cache (a day old by
  # default); this session needs the live value. Older servers have no such
  # variable, and no cache.
  def next_auto_increment(table)
    begin
      execute('SET SESSION information_schema_stats_expiry = 0')
    rescue ActiveRecord::StatementInvalid
      nil
    end
    select_value(<<~SQL).to_i
      SELECT AUTO_INCREMENT FROM information_schema.tables
      WHERE table_schema = DATABASE() AND table_name = #{quote(table)}
    SQL
  end
end
