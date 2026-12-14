class AddPartyRentToPurchaseSaleDetail < ActiveRecord::Migration[6.1]
  def change
    add_column :purchase_sale_details, :party_rent, :float, if_not_exists: true
  end
end
