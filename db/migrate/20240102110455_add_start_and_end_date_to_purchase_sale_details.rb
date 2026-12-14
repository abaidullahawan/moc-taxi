class AddStartAndEndDateToPurchaseSaleDetails < ActiveRecord::Migration[6.1]
  def change
    add_column :purchase_sale_details, :start_date, :datetime
    add_column :purchase_sale_details, :end_date, :datetime
  end
end
