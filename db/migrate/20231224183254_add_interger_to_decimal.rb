class AddIntergerToDecimal < ActiveRecord::Migration[6.1]
  def change
    change_column :product_stocks, :in_stock, :decimal
    change_column :product_stocks, :out_stock, :decimal
    change_column :product_stocks, :stock, :decimal
    change_column :product_stocks, :cost_price, :decimal
    change_column :product_stocks, :sale_price, :decimal
  end
end
