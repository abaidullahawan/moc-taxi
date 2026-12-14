# frozen_string_literal: true

module Restaurant
  # The tables of each area, and each table's default discount (Restaurant
  # settings).
  class TablesController < BaseController
    skip_before_action :require_restaurant_enabled
    before_action :require_can_update
    before_action :set_table, only: %i[edit update destroy]
    before_action :load_areas, only: %i[new create edit update]

    def new
      @table = Table.new(dining_area_id: params[:dining_area_id], seats: 4)
    end

    def edit; end

    def create
      @table = Table.new(table_params)
      if @table.save
        redirect_to restaurant_settings_path, notice: "#{@table.label} added."
      else
        render :new, status: :unprocessable_entity
      end
    end

    def update
      if @table.update(table_params)
        redirect_to restaurant_settings_path, notice: "#{@table.label} saved."
      else
        render :edit, status: :unprocessable_entity
      end
    end

    # A table with orders is kept for their history (restrict_with_error):
    # switch it off.
    def destroy
      if @table.destroy
        redirect_to restaurant_settings_path, notice: "#{@table.label} deleted."
      else
        redirect_to restaurant_settings_path, alert: "#{@table.label} has orders: switch it off instead."
      end
    end

    private

    def set_table
      @table = Table.find(params[:id])
    end

    def load_areas
      @areas = DiningArea.ordered.to_a
    end

    def table_params
      params.require(:restaurant_table)
            .permit(:dining_area_id, :name, :seats, :discount_type, :discount_value, :sort_order, :active)
    end
  end
end
