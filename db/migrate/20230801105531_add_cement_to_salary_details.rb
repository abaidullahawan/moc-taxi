class AddCementToSalaryDetails < ActiveRecord::Migration[6.1]
  def change
    add_column :salary_details, :cement, :float
  end
end
