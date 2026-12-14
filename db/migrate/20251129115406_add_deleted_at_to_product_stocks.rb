class AddDeletedAtToProductStocks < ActiveRecord::Migration[6.1]
  def change
    add_column :product_stocks, :deleted_at, :datetime
    add_index :product_stocks, :deleted_at
  end
end
