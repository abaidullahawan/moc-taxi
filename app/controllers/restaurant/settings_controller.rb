# frozen_string_literal: true

module Restaurant
  # Restaurant settings: the module on or off, how each ticket type prints
  # (Restaurant::Settings), and the areas and tables. Reachable while the
  # module is off, so it can be switched on.
  class SettingsController < BaseController
    skip_before_action :require_restaurant_enabled
    before_action :require_can_update, only: :update

    def show
      @areas = DiningArea.ordered.includes(:tables).to_a
    end

    def update
      restaurant_settings.update!(enabled: params[:enabled],
                                  tickets: params.fetch(:tickets, {}).permit(kot: %i[paper copies auto_print],
                                                                             bill: %i[paper copies auto_print]).to_h,
                                  delivery_charge: params[:delivery_charge])
      redirect_to restaurant_settings_path, notice: 'Restaurant settings saved.'
    end
  end
end
