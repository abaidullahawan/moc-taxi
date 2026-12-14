class AddReferencesToItems < ActiveRecord::Migration[6.1]
  def change
    # add_column :items, :product_group_id, :bigint
    # add_column :items, :product_category_id, :integer
    # add_column :items, :product_sub_category_id, :integer

    # # If you want indexes for faster queries:
    # add_index :items, :product_group_id
    # add_index :items, :product_category_id
    # add_index :items, :product_sub_category_id

    # # If you want actual foreign key constraints (optional but recommended):
    # add_foreign_key :items, :product_groups, column: :product_group_id
    # add_foreign_key :items, :product_categories, column: :product_category_id
    # add_foreign_key :items, :product_sub_categories, column: :product_sub_category_id
    
    
    # remove_foreign_key :items, column: :product_group_id if foreign_key_exists?(:items, column: :product_group_id)
    # remove_foreign_key :items, column: :product_category_id if foreign_key_exists?(:items, column: :product_category_id)
    # remove_foreign_key :items, column: :product_sub_category_id if foreign_key_exists?(:items, column: :product_sub_category_id)

    # # Drop columns
    # remove_column :items, :product_group_id if column_exists?(:items, :product_group_id)
    # remove_column :items, :product_category_id if column_exists?(:items, :product_category_id)
    # remove_column :items, :product_sub_category_id if column_exists?(:items, :product_sub_category_id)
  end
end