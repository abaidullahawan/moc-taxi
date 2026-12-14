class CreateProjectInvestments < ActiveRecord::Migration[6.1]
  def change
    create_table :project_investments do |t|
      t.references :sys_user
      t.references :project
      t.float :amount
      t.text :comment
      
      t.timestamps
    end
  end
end
