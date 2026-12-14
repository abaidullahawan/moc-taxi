class CreateMarkers < ActiveRecord::Migration[6.1]
  def change
    create_table :markers do |t|
      t.text :comment
      t.float :latitude
      t.float :longitude
      t.references :product

      t.timestamps
    end
  end
end
