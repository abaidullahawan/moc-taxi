class CreateMapImages < ActiveRecord::Migration[6.1]
  def change
    create_table :map_images do |t|
      t.string :name
      t.timestamps
    end
  end
end
