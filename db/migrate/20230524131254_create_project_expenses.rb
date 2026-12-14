class CreateProjectExpenses < ActiveRecord::Migration[6.1]
  def change
    create_table :project_expenses do |t|
      t.references :project
      t.float :amount
      t.string :project_expense_type
      t.text :comment

      t.timestamps
    end
  end
end
