# Two side tables for the warranty pages, each row linked to its serial_numbers
# row (serial_number_id):
#
#   warranties_in   Warranties In  -- serials in from suppliers: purchases, and
#                   what went back on purchase returns and supplier-side
#                   Damage / Settlements
#   warranties_out  Warranties Out -- serials out to customers: sales, and what
#                   came back on sale returns and customer-side Damage /
#                   Settlements
#
# serial_numbers stays as it is -- one row per serial per voucher, both sides,
# with its side column -- and each side table holds its side's rows again,
# with the link. The rows are copied across here, so the pages need no rebuild
# after this; WarrantySerials keeps both in step from here on.
#
# Tenant schemas differ, so every step is guarded on its own (MySQL does not
# roll DDL back; a half-run must finish on a retry): a table is created only if
# missing, and filled only while empty.
class SplitSerialNumbersIntoWarrantiesInAndOut < ActiveRecord::Migration[7.1]
  TABLES = {
    warranties_in: { side: 'purchase', keys: %i[purchase_id purchase_return_id settlement_id] },
    warranties_out: { side: 'sale', keys: %i[sale_id sale_return_id settlement_id] }
  }.freeze

  def up
    TABLES.each do |table, spec|
      create(table, spec[:keys]) unless table_exists?(table)
      add_column table, :serial_number_id, :bigint unless column_exists?(table, :serial_number_id)
      index_once table, :serial_number_id, unique: true
      index_once table, :product_id
      index_once table, :product_warranty_id
      index_once table, :voucher_date
      index_once table, %i[title product_id]
      index_once table, :sys_user_id
      spec[:keys].each { |key| index_once table, key }
      copy_from_serial_numbers(table, spec[:side])
    end
  end

  def down
    TABLES.each_key { |table| drop_table table if table_exists?(table) }
  end

  private

  def create(table, keys)
    create_table table do |t|
      t.bigint :serial_number_id
      t.string :title
      t.string :serial_type
      t.bigint :product_id
      t.bigint :product_warranty_id
      keys.each { |key| t.bigint key }
      t.integer :sys_user_id
      t.datetime :voucher_date
      t.decimal :price, precision: 15, scale: 2
      t.timestamps
    end
  end

  def index_once(table, columns, **options)
    add_index table, columns, **options unless index_exists?(table, columns)
  end

  # The side's serial_numbers rows, oldest first, each linked by its id, with
  # whichever of the other columns both tables have.
  def copy_from_serial_numbers(table, side)
    return unless table_exists?(:serial_numbers) && column_exists?(:serial_numbers, :side)
    return if select_value("SELECT 1 FROM #{quote_table_name(table)} LIMIT 1")

    columns = (connection.columns(table).map(&:name) & connection.columns(:serial_numbers).map(&:name)) - %w[id serial_number_id]
    list = columns.map { |c| quote_column_name(c) }.join(', ')
    execute <<~SQL.squish
      INSERT INTO #{quote_table_name(table)} (serial_number_id, #{list})
      SELECT id, #{list} FROM #{quote_table_name(:serial_numbers)}
      WHERE side = #{quote(side)} ORDER BY id
    SQL
  end
end
