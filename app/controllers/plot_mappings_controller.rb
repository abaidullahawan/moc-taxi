class PlotMappingsController < ApplicationController
  def index
    @map_image = MapImage.new
    
  end

  def create
    @map_image = MapImage.new(map_image_params)

    if @map_image.save
      redirect_to plot_mappings_path, notice: 'Map image was successfully created.'
    else
      render :index
    end
  end

  private

  def map_image_params
    params.require(:map_image).permit(:name, :point1_longitude, :point1_latitude, :point2_longitude, :point2_latitude, :point3_longitude, :point3_latitude, :point4_longitude, :point4_latitude, :enable_feature, :coordinates)
  end
end