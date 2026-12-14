class AddDeletedAtAndSupplierIdToExpenses < ActiveRecord::Migration[6.1]
  def change
    unless column_exists?(:expenses, :deleted_at)
      add_column :expenses, :deleted_at, :datetime
      add_index :expenses, :deleted_at
    end

    unless column_exists?(:expenses, :supplier_id)
      add_column :expenses, :supplier_id, :integer
      add_index :expenses, :supplier_id
      add_foreign_key :expenses, :sys_users, column: :supplier_id
    end

    unless column_exists?(:expense_entries, :supplier_id)
      add_column :expense_entries, :supplier_id, :integer
      add_index :expense_entries, :supplier_id
      add_foreign_key :expense_entries, :sys_users, column: :supplier_id
    end
  end
end

