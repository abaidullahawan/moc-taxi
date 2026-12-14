class AddDeletedAtToExpenseType < ActiveRecord::Migration[6.1]
  def change
    add_column :expense_types, :deleted_at, :datetime
    add_index :expense_types, :deleted_at
  end
end
