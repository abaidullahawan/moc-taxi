class AddDeleteAtToLedgers < ActiveRecord::Migration[6.1]
  def change
    add_column :staff_ledger_books, :deleted_at, :datetime
    add_index :staff_ledger_books, :deleted_at

    add_column :ledger_books, :deleted_at, :datetime
    add_index :ledger_books, :deleted_at
  end
end