class AddThakdarMazdoriToPurchaseSaleItems < ActiveRecord::Migration[6.1]
  def change
    add_column :purchase_sale_items, :thakadar_mazdoori, :float
  end
end
