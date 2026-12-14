# Indexes for the date-range and per-product totals behind the dashboard, the
# sales/purchase lists and the products list. Found on 2026-11-16, when those
# pages took 4–11 s on production:
#
#   sales / purchases     no index on created_at. Every "between these dates"
#                         figure (dashboard cards, the list's sale-of-the-day
#                         tab, reports) read the whole table, and the list's
#                         ORDER BY created_at DESC LIMIT 25 sorted every row to
#                         show 25. (kind, deleted_at, created_at) serves the
#                         filtered figures; (deleted_at, created_at) the list.
#   sale_items            the products list's per-product totals. Covering, so
#                         they are read from the index alone.
#   serial_numbers        (product_id, title, ...) covers the per-serial stock
#                         sums (SerialNumber.in_stock_counts, the mobile-shop
#                         shelf), which group every row by product and serial;
#                         (voucher_date, side, serial_type) the period counts.
#
# On EWS data these took the queries from 40–390 ms to 4–170 ms.
#
# Guarded, because migrations run per tenant database and tenant schemas differ.
# MySQL 8 builds secondary indexes in place without blocking writes.
class AddReportingIndexes < ActiveRecord::Migration[7.1]
  INDEXES = {
    sales: {
      'index_sales_on_kind_deleted_at_created_at' => %i[kind deleted_at created_at],
      'index_sales_on_deleted_at_and_created_at'  => %i[deleted_at created_at]
    },
    purchases: {
      'index_purchases_on_kind_deleted_at_created_at' => %i[kind deleted_at created_at],
      'index_purchases_on_deleted_at_and_created_at'  => %i[deleted_at created_at]
    },
    sale_items: {
      'index_sale_items_on_product_totals' =>
        %i[product_id deleted_at kind quantity total_sale_price total_cost_price]
    },
    serial_numbers: {
      'index_serial_numbers_on_product_stock' => %i[product_id title serial_type side voucher_date price],
      'index_serial_numbers_on_voucher_date_side_type' => %i[voucher_date side serial_type]
    }
  }.freeze

  def up
    each_index do |table, name, columns|
      next if index_name_exists?(table, name)

      add_index table, columns, name: name
    end
  end

  def down
    each_index do |table, name, _columns|
      remove_index table, name: name if index_name_exists?(table, name)
    end
  end

  private

  # Only the indexes whose table and every column exist in this tenant.
  def each_index
    INDEXES.each do |table, indexes|
      next unless table_exists?(table)

      indexes.each do |name, columns|
        next unless columns.all? { |c| column_exists?(table, c) }

        yield table, name, columns
      end
    end
  end
end
