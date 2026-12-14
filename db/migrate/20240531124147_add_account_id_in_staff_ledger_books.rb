class AddAccountIdInStaffLedgerBooks < ActiveRecord::Migration[6.1]
  def change
    add_reference :staff_ledger_books, :account
  end
end
