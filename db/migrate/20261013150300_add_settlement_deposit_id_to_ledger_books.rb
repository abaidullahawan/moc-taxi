# "Add payment" on Damage / Settlement: a later payment towards one settlement
# -- cash refunded to the customer, or paid back by the supplier -- is a party
# ledger row tagged with that settlement, as the other vouchers' later payments
# are (sale_deposit_id, purchase_deposit_id, ...).
#
# Each step is guarded on its own: tenant schemas differ, and MySQL does not
# roll DDL back, so a half-applied run has to be able to finish on a retry.
class AddSettlementDepositIdToLedgerBooks < ActiveRecord::Migration[7.1]
  def up
    return unless table_exists?(:ledger_books)

    add_column :ledger_books, :settlement_deposit_id, :bigint unless column_exists?(:ledger_books, :settlement_deposit_id)
    add_index :ledger_books, :settlement_deposit_id unless index_exists?(:ledger_books, :settlement_deposit_id)
  end

  def down
    return unless table_exists?(:ledger_books)

    remove_index :ledger_books, :settlement_deposit_id if index_exists?(:ledger_books, :settlement_deposit_id)
    remove_column :ledger_books, :settlement_deposit_id if column_exists?(:ledger_books, :settlement_deposit_id)
  end
end
