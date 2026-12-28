class CreatePurchaseSaleHotelDetails < ActiveRecord::Migration[6.1]
  def change
    create_table :purchase_sale_hotel_details, id: :integer do |t|
      t.integer :purchase_sale_detail_id, null: false
      t.string :city, null: false, default: "makkah"
      t.text :details
      t.integer :position, default: 0, null: false

      t.timestamps
    end

    add_index :purchase_sale_hotel_details, :purchase_sale_detail_id
    add_foreign_key :purchase_sale_hotel_details, :purchase_sale_details, column: :purchase_sale_detail_id
  end
end