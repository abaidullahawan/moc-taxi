# Serials taken out of stock, or put in, without an invoice (SerialAdjustment):
# a serial stock-take writes off the serials that left the shelf with no
# record, and enters the ones on the shelf the system never had -- opening
# stock too. Each holds its serials in product_warranties rows like an
# invoice does (serial_adjustment_id), so serial_numbers and the Warranties In
# / Out tables carry the key as well.
#
# Tenant schemas differ, so every step is guarded on its own (MySQL does not
# roll DDL back; a half-run must finish on a retry).
class CreateSerialAdjustments < ActiveRecord::Migration[7.1]
  KEYED = %i[product_warranties serial_numbers warranties_in warranties_out].freeze

  def up
    unless table_exists?(:serial_adjustments)
      create_table :serial_adjustments do |t|
        t.bigint :product_id, null: false
        t.string :kind, null: false
        t.string :batch
        t.bigint :user_id
        t.string :user_name
        t.text :note
        t.decimal :stock_at, precision: 15, scale: 4
        t.integer :in_stock_before
        t.text :kept
        t.text :filled
        t.timestamps
        t.datetime :deleted_at
      end
    end
    %i[product_id batch deleted_at].each do |column|
      add_index :serial_adjustments, column unless index_exists?(:serial_adjustments, column)
    end

    KEYED.each do |table|
      next unless table_exists?(table)

      add_column table, :serial_adjustment_id, :bigint unless column_exists?(table, :serial_adjustment_id)
      add_index table, :serial_adjustment_id unless index_exists?(table, :serial_adjustment_id)
    end
  end

  def down
    KEYED.each do |table|
      next unless table_exists?(table)

      remove_index table, :serial_adjustment_id if index_exists?(table, :serial_adjustment_id)
      remove_column table, :serial_adjustment_id if column_exists?(table, :serial_adjustment_id)
    end
    drop_table :serial_adjustments if table_exists?(:serial_adjustments)
  end
end
