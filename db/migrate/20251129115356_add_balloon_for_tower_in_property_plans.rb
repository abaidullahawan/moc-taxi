class AddBalloonForTowerInPropertyPlans < ActiveRecord::Migration[6.1]
  def change
    add_column :property_plans, :balloon_payment, :float, default: 0
  end
end