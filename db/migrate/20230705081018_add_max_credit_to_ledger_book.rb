class AddMaxCreditToLedgerBook < ActiveRecord::Migration[6.1]
  def change
    add_column :ledger_books, :max_credit, :float
  end
end
