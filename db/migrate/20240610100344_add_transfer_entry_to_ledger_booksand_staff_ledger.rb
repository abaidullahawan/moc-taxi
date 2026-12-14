class AddTransferEntryToLedgerBooksandStaffLedger < ActiveRecord::Migration[6.1]
  def change
    add_column :ledger_books, :transfer_entry_id, :integer
    add_column :staff_ledger_books, :transfer_entry_id, :integer
  end
end
