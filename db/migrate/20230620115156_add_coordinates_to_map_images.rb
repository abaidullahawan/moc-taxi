class AddCoordinatesToMapImages < ActiveRecord::Migration[6.1]
  def change
    add_column :map_images, :coordinates, :json
  end
end
