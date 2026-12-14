class AddExternalCommentsToOrdersAndPurchaseSaleDetails < ActiveRecord::Migration[6.1]
  def change
    add_column :orders, :external_comments, :text
    add_column :purchase_sale_details, :external_comments, :text
  end
end
