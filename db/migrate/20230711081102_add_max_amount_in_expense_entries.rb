class AddMaxAmountInExpenseEntries < ActiveRecord::Migration[6.1]
  def change
    add_column :expense_entries, :max_amount, :float
  end
end
