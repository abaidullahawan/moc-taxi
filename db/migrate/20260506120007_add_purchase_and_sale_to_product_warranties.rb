# frozen_string_literal: true

class AddPurchaseAndSaleToProductWarranties < ActiveRecord::Migration[6.1]
  def change
    add_column :product_warranties, :purchase_id, :bigint, if_not_exists: true
    add_column :product_warranties, :sale_id, :bigint, if_not_exists: true

    add_index :product_warranties, :purchase_id, name: "index_product_warranties_on_purchase_id", if_not_exists: true
    add_index :product_warranties, :sale_id, name: "index_product_warranties_on_sale_id", if_not_exists: true
  end
end
