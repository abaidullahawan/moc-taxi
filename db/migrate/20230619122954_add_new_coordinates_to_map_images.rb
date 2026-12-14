class AddNewCoordinatesToMapImages < ActiveRecord::Migration[6.1]
  def change
    add_column :map_images, :point5_longitude, :float
    add_column :map_images, :point5_latitude, :float
    add_column :map_images, :point6_longitude, :float
    add_column :map_images, :point6_latitude, :float
    add_column :map_images, :point7_longitude, :float
    add_column :map_images, :point7_latitude, :float
    add_column :map_images, :point8_longitude, :float
    add_column :map_images, :point8_latitude, :float
    add_column :map_images, :point9_longitude, :float
    add_column :map_images, :point9_latitude, :float
    add_column :map_images, :point10_longitude, :float
    add_column :map_images, :point10_latitude, :float
  end
end
