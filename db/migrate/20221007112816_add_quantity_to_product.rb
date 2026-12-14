class AddQuantityToProduct < ActiveRecord::Migration[6.1]
  def change
    add_column :products, :quantity_type, :integer
    add_column :products, :weight_type, :integer
  end
end
