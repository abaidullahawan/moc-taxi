class AddColumnsForTowerInPropertyPlans < ActiveRecord::Migration[6.1]
  def change
    add_column :property_plans, :booking, :float, default: 0
    add_column :property_plans, :digging, :float, default: 0
    add_column :property_plans, :grey, :float, default: 0
    add_column :property_plans, :possession, :float, default: 0
    add_column :property_plans, :installment, :float, default: 0
    add_column :property_plans, :six_month_installment, :float, default: 0
  end
end
