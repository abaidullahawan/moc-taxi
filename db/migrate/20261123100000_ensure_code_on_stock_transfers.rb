# Re-applies the stock_transfers part of 20261106100000_add_more_voucher_codes
# on any tenant that is missing the column.
#
# On 17 production tenants (ews, branch_testing_ews, euroerp_prod and others,
# checked 2026-11-23) AddMoreVoucherCodes was recorded as run before
# 20261103100000_create_branches created stock_transfers, so its
# `if table_exists?(:stock_transfers)` step skipped and the table never got its
# code column. db:migrate skips a recorded version, so that migration can never
# repair it. /stock_transfers then failed there: NoMethodError `code` with
# voucher prefixes set (StockTransfer.codes_in_use? true), Unknown column
# stock_transfers.code without them (its where.not(code: nil) check).
#
# A no-op wherever the column and index already exist. Each step is guarded on
# its own: MySQL does not roll DDL back.
class EnsureCodeOnStockTransfers < ActiveRecord::Migration[7.1]
  def up
    return unless table_exists?(:stock_transfers)

    add_column :stock_transfers, :code, :string unless column_exists?(:stock_transfers, :code)
    add_index :stock_transfers, :code unless index_exists?(:stock_transfers, :code)
  end

  # The column belongs to AddMoreVoucherCodes; rolling this back leaves it.
  def down; end
end
