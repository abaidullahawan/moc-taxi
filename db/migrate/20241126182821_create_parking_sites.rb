class CreateParkingSites < ActiveRecord::Migration[6.1]
  def change
    create_table :parking_sites do |t|
      t.string :company
      t.string :status
      t.string :vehicle_no
      t.string :validity
      t.string :parking_level
      t.date :pass_start
      t.date :pass_end
      t.string :vehicle_1
      t.string :vehicle_2
      t.string :vehicle_3
      t.string :vehicle_4
      t.string :vehicle_5
      t.string :vehicle_6
      t.string :vehicle_7
      t.string :vehicle_8

      t.timestamps
    end
  end
end
