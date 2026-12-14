class AddPerSqrftToProducts < ActiveRecord::Migration[6.1]
  def change
    add_column :products, :persqrft, :boolean, default: false
  end
end
