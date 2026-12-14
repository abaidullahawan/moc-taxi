# IMEI tracking for phones.
#
# A product tracked per unit (with_serial) now says what each unit's number is:
# products.serial_kind is 'serial' (the default, and NULL on existing rows) or
# 'imei'. For an IMEI product the unit's one identifier, kept where serials have
# always been kept (product_warranties.serial, serial_numbers.title), is IMEI 1.
# Stock, returns, warranties and the stock-take therefore work on it unchanged.
#
# A phone has other numbers too, all optional, entered on the purchase that
# brings it in: IMEI 2 (dual-SIM), the maker's serial number, and the EID
# (eSIM). Any of them finds the phone afterwards.
#
#   product_warranties.unit_details   JSON, { IMEI1 => { "imei_2" =>,
#                                     "device_serial" =>, "eid" => } }. Keyed by
#                                     IMEI 1, so the numbers follow the phone
#                                     through a reorder of the serial box.
#   serial_numbers.imei_2 /           each unit's numbers, written by
#     .device_serial / .eid           WarrantySerials. Every later row of the
#                                     same phone (its sale, a return) carries
#                                     them too, so scanning any of them finds
#                                     the unit.
#   warranties_in / warranties_out    the same columns, which WarrantySerials
#                                     mirrors like every column they share
#                                     with serial_numbers.
#
# Guarded, because migrations run per tenant database and tenant schemas differ.
class AddImeiTracking < ActiveRecord::Migration[7.1]
  UNIT_COLUMNS = { imei_2: 32, device_serial: 64, eid: 32 }.freeze

  def up
    if table_exists?(:products) && !column_exists?(:products, :serial_kind)
      add_column :products, :serial_kind, :string, limit: 10
    end

    if table_exists?(:product_warranties) && !column_exists?(:product_warranties, :unit_details)
      add_column :product_warranties, :unit_details, :text
    end

    %i[serial_numbers warranties_in warranties_out].each do |table|
      next unless table_exists?(table)

      UNIT_COLUMNS.each do |column, limit|
        add_column table, column, :string, limit: limit unless column_exists?(table, column)
        add_index table, column unless index_exists?(table, column)
      end
    end
  end

  def down
    %i[serial_numbers warranties_in warranties_out].each do |table|
      next unless table_exists?(table)

      UNIT_COLUMNS.each_key do |column|
        next unless column_exists?(table, column)

        remove_index table, column if index_exists?(table, column)
        remove_column table, column
      end
    end
    remove_column :product_warranties, :unit_details if column_exists?(:product_warranties, :unit_details)
    remove_column :products, :serial_kind if column_exists?(:products, :serial_kind)
  end
end
