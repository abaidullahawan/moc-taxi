# app/controllers/markers_controller.rb
class MarkersController < ApplicationController

  def index
    @q = Marker.ransack(params[:q])
    @markers_data = @q.result
  end

  def create
    @marker = Marker.new(marker_params)
    @marker.product = Product.find_by(title: params[:marker][:product_title])

    if @marker.save
      render json: { longitude: @marker.longitude, latitude: @marker.latitude }
    else
      render json: { errors: @marker.errors.full_messages }, status: :unprocessable_entity
    end
  end
  
  def edit
  end

  def update
    @marker = Marker.find(params[:id])
    if @marker.update(marker_params)
      render json: { longitude: @marker.longitude, latitude: @marker.latitude }
    else
      render json: { errors: @marker.errors.full_messages }, status: :unprocessable_entity
    end
  end


  def destroy
    @marker = Marker.find(params[:id])
    @marker.destroy

    head :no_content
  end

  def markers_request
    @markers = Marker.all
    render json: { markerData: @markers }
  end


  private

  def marker_params
    params.require(:marker).permit(:comment, :longitude, :latitude)
  end
end
