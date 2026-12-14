class AddHotelsToPurchaseSaleDetails < ActiveRecord::Migration[6.1]
  def change
    add_column :purchase_sale_details, :makkah_hotel, :string
    add_column :purchase_sale_details, :madinah_hotel, :string
  end
end
