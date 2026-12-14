class CreateProductGroups < ActiveRecord::Migration[6.1]
  def change
    # Create table only if it does NOT exist
    unless table_exists?(:product_groups)
      create_table :product_groups do |t|
        t.string :code
        t.string :title
        t.text :comment

        t.timestamps
      end
    end

    # Add reference only if it does NOT exist
    unless column_exists?(:products, :product_group_id)
      add_reference :products, :product_group, null: true, foreign_key: true
    end
  end

end
