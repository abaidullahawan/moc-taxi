class AddFieldsToMapImage < ActiveRecord::Migration[6.1]
  def change
    add_column :map_images, :first_coordinate, :float, array: true, default: []
    add_column :map_images, :second_coordinate, :float, array: true, default: []
    add_column :map_images, :third_coordinate, :float, array: true, default: []
    add_column :map_images, :fourth_coordinate, :float, array: true, default: []
    add_column :map_images, :image, :string
  end
end
