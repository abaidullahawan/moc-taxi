class AddCodeToExpenseType < ActiveRecord::Migration[6.1]
  def change
    add_column :expense_types, :code, :string, if_not_exists:true
    change_column :expense_entries, :amount, :decimal
    change_column :expenses, :expense, :decimal
  end
end