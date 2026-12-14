class AddEnableFeatureToMapImage < ActiveRecord::Migration[6.1]
  def change
    add_column :map_images, :enable_feature, :boolean
  end
end
