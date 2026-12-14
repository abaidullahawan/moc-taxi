class AddDepositTypeToPurchaseSaleDetails < ActiveRecord::Migration[6.1]
  def change
    add_column :purchase_sale_details, :deposit_type, :string
  end
end
