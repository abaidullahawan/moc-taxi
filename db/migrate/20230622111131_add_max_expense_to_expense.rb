class AddMaxExpenseToExpense < ActiveRecord::Migration[6.1]
  def change
    add_column :expenses, :max_expense, :integer
  end
end
