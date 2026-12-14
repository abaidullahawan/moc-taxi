# frozen_string_literal: true

module Restaurant
  # The floor's areas and their service charge (Restaurant settings).
  class DiningAreasController < BaseController
    skip_before_action :require_restaurant_enabled
    before_action :require_can_update
    before_action :set_area, only: %i[edit update destroy]

    def new
      @area = DiningArea.new(sort_order: DiningArea.maximum(:sort_order).to_i + 1)
    end

    def edit; end

    def create
      @area = DiningArea.new(area_params)
      if @area.save
        redirect_to restaurant_settings_path, notice: "#{@area.name} added."
      else
        render :new, status: :unprocessable_entity
      end
    end

    def update
      if @area.update(area_params)
        redirect_to restaurant_settings_path, notice: "#{@area.name} saved."
      else
        render :edit, status: :unprocessable_entity
      end
    end

    # An area with tables is not deleted (restrict_with_error): switch it off.
    def destroy
      if @area.destroy
        redirect_to restaurant_settings_path, notice: "#{@area.name} deleted."
      else
        redirect_to restaurant_settings_path, alert: "#{@area.name} has tables: switch it off instead."
      end
    end

    private

    def set_area
      @area = DiningArea.find(params[:id])
    end

    def area_params
      params.require(:restaurant_dining_area)
            .permit(:name, :service_charge_type, :service_charge_value, :sort_order, :active)
    end
  end
end
