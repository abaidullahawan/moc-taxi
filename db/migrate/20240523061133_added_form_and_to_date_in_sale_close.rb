class AddedFormAndToDateInSaleClose < ActiveRecord::Migration[6.1]
  def change
    add_column :sale_closes, :data_from, :datetime
    add_column :sale_closes, :data_to, :datetime
    add_column :sale_closes, :data_type, :string
  end
end
