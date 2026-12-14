class AddDeletedAtToExpenseEntry < ActiveRecord::Migration[6.1]
  def change
    add_column :expense_entries, :deleted_at, :datetime
    add_index :expense_entries, :deleted_at
  end
end
