class CreatePlotMapImages < ActiveRecord::Migration[6.1]
  def change
    create_table :plot_map_images do |t|
      t.float :point1_longitude
      t.float :point1_latitude
      t.float :point2_longitude
      t.float :point2_latitude
      t.float :point3_longitude
      t.float :point3_latitude
      t.float :point4_longitude
      t.float :point4_latitude
      t.string :name

      t.timestamps
    end
  end
end
