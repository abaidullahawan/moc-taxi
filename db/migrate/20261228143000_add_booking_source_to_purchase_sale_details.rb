class AddBookingSourceToPurchaseSaleDetails < ActiveRecord::Migration[7.1]
  def change
    add_column :purchase_sale_details, :booking_source, :string, if_not_exists: true
  end
end