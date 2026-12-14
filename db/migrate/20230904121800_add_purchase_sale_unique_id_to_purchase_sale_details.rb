class AddPurchaseSaleUniqueIdToPurchaseSaleDetails < ActiveRecord::Migration[6.1]
  def change
    add_column :purchase_sale_details, :purchase_id, :integer, if_not_exists: true
  end
end
