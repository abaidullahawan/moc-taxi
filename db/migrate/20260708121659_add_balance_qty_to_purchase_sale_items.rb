class AddBalanceQtyToPurchaseSaleItems < ActiveRecord::Migration[6.1]
  def change
    add_column :purchase_sale_items, :balance_qty, :float
  end
end
