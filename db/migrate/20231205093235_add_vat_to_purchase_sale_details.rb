class AddVatToPurchaseSaleDetails < ActiveRecord::Migration[6.1]
  def change
    add_column :purchase_sale_details, :vat, :float, default: 0
    add_column :purchase_sale_details, :vat_prct, :float, default: 0
  end
end
