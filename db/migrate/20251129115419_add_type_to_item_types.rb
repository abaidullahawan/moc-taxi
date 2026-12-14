class AddTypeToItemTypes < ActiveRecord::Migration[6.1]  
  def change
    add_column :item_types, :group, :integer unless column_exists?(:item_types, :group)
    add_column :product_groups, :group, :integer unless column_exists?(:product_groups, :group)
    add_column :product_categories, :group, :integer unless column_exists?(:product_categories, :group)
    add_column :product_sub_categories, :group, :integer unless column_exists?(:product_sub_categories, :group)
  end
end
