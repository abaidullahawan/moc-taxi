class AddColumnsInExpenseEntries < ActiveRecord::Migration[6.1]
  def change
		add_column :expense_entries, :credit, :decimal
		add_column :expense_entries, :debit, :decimal
		add_column :expenses, :credit, :decimal
		add_column :expenses, :debit, :decimal
		# ExpenseEntry.update_all('debit=amount')
		# Expense.update_all('debit=expense')
  end
end
