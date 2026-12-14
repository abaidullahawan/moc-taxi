class AddMaxCreditAndMaxDebitToStaffLedgerBooks < ActiveRecord::Migration[6.1]
  def change
    add_column :staff_ledger_books, :max_credit, :float
    add_column :staff_ledger_books, :max_debit, :float
  end
end

