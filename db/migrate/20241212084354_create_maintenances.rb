class CreateMaintenances < ActiveRecord::Migration[6.1]
  def change
    create_table :maintenances do |t|
      t.string :staff_name
      t.string :item
      t.string :range
      t.string :product_change
      t.text :comment

      t.timestamps
    end
  end
end
