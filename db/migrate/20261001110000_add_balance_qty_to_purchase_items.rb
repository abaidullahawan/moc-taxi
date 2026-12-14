# purchase_sale_items.balance_qty is the quantity of an InWard lot still held
# (PurchaseSaleItem#sync_cold_storage_balance_qty), read by the pending-bills
# page. InWard vouchers move to `purchases` in the voucher backfill
# (VoucherSplit::Backfill), so their lines need the column there.
#
# Guarded: tenant schemas differ, and MySQL does not roll DDL back.
class AddBalanceQtyToPurchaseItems < ActiveRecord::Migration[7.1]
  def up
    return unless table_exists?(:purchase_items)

    add_column :purchase_items, :balance_qty, :float unless column_exists?(:purchase_items, :balance_qty)
  end

  def down
    return unless table_exists?(:purchase_items)

    remove_column :purchase_items, :balance_qty if column_exists?(:purchase_items, :balance_qty)
  end
end
