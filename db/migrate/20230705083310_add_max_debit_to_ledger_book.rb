class AddMaxDebitToLedgerBook < ActiveRecord::Migration[6.1]
  def change
    add_column :ledger_books, :max_debit, :float
  end
end
