# Soft delete for the split voucher line items.
#
# Sale, Purchase, SaleReturn and PurchaseReturn are acts_as_paranoid and their
# index pages offer Archived -> Restore, but their line items were plain rows:
# archiving a voucher ran `dependent: :destroy` and hard-deleted every line, so
# Restore brought back a header with no lines, no stock movement and no
# payment/ledger. With deleted_at here the lines are soft-deleted alongside the
# voucher and restored with it (see VoucherLineItem).
#
# Tenants' schemas differ (aazestate_production, restored from a dump, has no
# sale_items at all), and one failing tenant stops db:migrate for every tenant
# after it. So each table and each step is guarded on its own: MySQL does not
# roll DDL back, and a retry must finish what a failed run started.
class AddDeletedAtToVoucherLineItems < ActiveRecord::Migration[6.1]
  TABLES = %i[sale_items purchase_items sale_return_items purchase_return_items].freeze

  def up
    TABLES.each do |table|
      next unless table_exists?(table)

      add_column table, :deleted_at, :datetime unless column_exists?(table, :deleted_at)
      add_index table, :deleted_at unless index_exists?(table, :deleted_at)
    end
  end

  def down
    TABLES.each do |table|
      next unless table_exists?(table)

      remove_index table, :deleted_at if index_exists?(table, :deleted_at)
      remove_column table, :deleted_at if column_exists?(table, :deleted_at)
    end
  end
end
