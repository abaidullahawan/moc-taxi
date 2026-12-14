class MaxCreditInExpenseEntry < ActiveRecord::Migration[6.1]
  def change
    add_column :expense_entries, :max_credit, :float
  end
end
