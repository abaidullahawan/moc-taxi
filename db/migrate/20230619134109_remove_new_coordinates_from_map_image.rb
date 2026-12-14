class RemoveNewCoordinatesFromMapImage < ActiveRecord::Migration[6.1]
  def change
    remove_column :map_images, :point5_longitude, :float
    remove_column :map_images, :point5_latitude, :float
    remove_column :map_images, :point6_longitude, :float
    remove_column :map_images, :point6_latitude, :float
    remove_column :map_images, :point7_longitude, :float
    remove_column :map_images, :point7_latitude, :float
    remove_column :map_images, :point8_longitude, :float
    remove_column :map_images, :point8_latitude, :float
    remove_column :map_images, :point9_longitude, :float
    remove_column :map_images, :point9_latitude, :float
    remove_column :map_images, :point10_longitude, :float
    remove_column :map_images, :point10_latitude, :float
  end
end
