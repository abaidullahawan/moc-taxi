class AddCoordinatesToMapImage < ActiveRecord::Migration[6.1]
  def change
    add_column :map_images, :point1_longitude, :float
    add_column :map_images, :point1_latitude, :float
    add_column :map_images, :point2_longitude, :float
    add_column :map_images, :point2_latitude, :float
    add_column :map_images, :point3_longitude, :float
    add_column :map_images, :point3_latitude, :float
    add_column :map_images, :point4_longitude, :float
    add_column :map_images, :point4_latitude, :float
  end
end
