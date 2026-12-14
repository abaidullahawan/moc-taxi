class MapImagesController < ApplicationController
  def index
    @map_images = MapImage.all
    @options_for_select = MapImage.all

    render json: { 
      status: 'success', 
      data: @map_images.map do |map|
        map
      end
    }
  end

  def new
    @map_image = MapImage.new
  end

  def create
    @map_image = MapImage.new(map_image_params)

    if @map_image.save
      redirect_to @map_image, notice: 'Map image was successfully created.'
    else
      render :new
    end
  end

  def destroy
    @map_image = MapImage.find(params[:id])
    @map_image.destroy
    
    head :no_content
  end

  private

  def map_image_params
    params.require(:map_image).permit(:name, :point1_longitude, :point1_latitude, :point2_longitude, :point2_latitude, :point3_longitude, :point3_latitude, :point4_longitude, :point4_latitude, :enable_feature, :coordinates)
  end
end
