# "Add payment" on returns: a later payment towards one return -- the supplier
# paying a purchase return back, or a sale return refunded to the customer --
# is a party ledger row tagged with that return, as purchases' and sales'
# later payments are tagged with purchase_deposit_id / sale_deposit_id.
#
# Each step is guarded on its own: tenant schemas differ, and MySQL does not
# roll DDL back, so a half-applied run has to be able to finish on a retry.
class AddReturnDepositIdsToLedgerBooks < ActiveRecord::Migration[7.1]
  COLUMNS = %i[sale_return_deposit_id purchase_return_deposit_id].freeze

  def up
    return unless table_exists?(:ledger_books)

    COLUMNS.each do |column|
      add_column :ledger_books, column, :bigint unless column_exists?(:ledger_books, column)
      add_index :ledger_books, column unless index_exists?(:ledger_books, column)
    end
  end

  def down
    return unless table_exists?(:ledger_books)

    COLUMNS.each do |column|
      remove_index :ledger_books, column if index_exists?(:ledger_books, column)
      remove_column :ledger_books, column if column_exists?(:ledger_books, column)
    end
  end
end
