# "Add Deposit" for the split sales invoices: a further payment against a Sale
# is a party ledger row tagged with the sale it pays towards.
#
# ledger_books.sale_other_payment cannot carry that tag. It holds legacy
# purchase_sale_detail ids, and a Sale id can be the same number, so the two
# could not be told apart. sale_deposit_id only ever points at sales.id.
#
# Each step is guarded on its own: tenant schemas differ, and MySQL does not
# roll DDL back, so a half-applied run has to be able to finish on a retry.
class AddSaleDepositIdToLedgerBooks < ActiveRecord::Migration[7.1]
  def up
    return unless table_exists?(:ledger_books)

    add_column :ledger_books, :sale_deposit_id, :bigint unless column_exists?(:ledger_books, :sale_deposit_id)
    add_index :ledger_books, :sale_deposit_id unless index_exists?(:ledger_books, :sale_deposit_id)
  end

  def down
    return unless table_exists?(:ledger_books)

    remove_index :ledger_books, :sale_deposit_id if index_exists?(:ledger_books, :sale_deposit_id)
    remove_column :ledger_books, :sale_deposit_id if column_exists?(:ledger_books, :sale_deposit_id)
  end
end
