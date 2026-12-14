class RemoveColumnsFromMapImage < ActiveRecord::Migration[6.1]
  def change
    remove_column :map_images, :first_coordinate, :float
    remove_column :map_images, :second_coordinate, :float
    remove_column :map_images, :third_coordinate, :float
    remove_column :map_images, :fourth_coordinate, :float
    remove_column :map_images, :image, :string
  end
end

