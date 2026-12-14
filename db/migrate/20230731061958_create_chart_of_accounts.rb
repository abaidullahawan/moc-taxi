class CreateChartOfAccounts < ActiveRecord::Migration[6.1]
  def change
    create_table :chart_of_accounts do |t|
      t.text :title
      t.integer :parent_id
      t.float :balance
      t.string :status
      t.string :code
      t.string :nature
      t.string :area

      t.timestamps
    end
  end
end
