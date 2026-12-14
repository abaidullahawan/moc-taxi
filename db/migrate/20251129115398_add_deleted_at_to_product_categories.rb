class AddDeletedAtToProductCategories < ActiveRecord::Migration[6.1]
  def change
    add_column :product_categories, :deleted_at, :datetime
    add_index :product_categories, :deleted_at

    add_column :product_sub_categories, :deleted_at, :datetime
    add_index :product_sub_categories, :deleted_at
  end
end
