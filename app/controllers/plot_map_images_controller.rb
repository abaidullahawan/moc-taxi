class PlotMapImagesController < ApplicationController
  def index
    @plot_map_images = PlotMapImages.all

    render json: { 
      status: 'success', 
      data: @plot_map_images.map do |map|
        map
      end
    }
  end
end