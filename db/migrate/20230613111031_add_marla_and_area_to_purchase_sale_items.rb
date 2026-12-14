class AddMarlaAndAreaToPurchaseSaleItems < ActiveRecord::Migration[6.1]
  def change
    add_column :purchase_sale_items, :marla, :float
    add_column :purchase_sale_items, :square_feet, :float
  end
end
