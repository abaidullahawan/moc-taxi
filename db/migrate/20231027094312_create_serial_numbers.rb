class CreateSerialNumbers < ActiveRecord::Migration[6.1]
  def change
    create_table :serial_numbers do |t|
      t.string :title
      t.string :serial_type
      t.references :product
      t.references :product_warranty

      t.timestamps
    end
  end
end
