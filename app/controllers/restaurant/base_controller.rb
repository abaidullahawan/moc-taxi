# frozen_string_literal: true

module Restaurant
  # The restaurant screens: one permission module, restaurant
  # (ApplicationController#check_access), and only while the module is switched
  # on in Restaurant settings (Restaurant::Settings). A refusal from a service
  # (Restaurant::Error) goes back to the page with its message.
  class BaseController < ApplicationController
    before_action :check_access
    before_action :require_fast_food
    before_action :require_restaurant_tables
    before_action :require_restaurant_enabled
    helper_method :restaurant_settings, :can_void?

    rescue_from Restaurant::Error do |error|
      redirect_back fallback_location: restaurant_root_path, alert: error.message
    end

    private

    def restaurant_settings
      @restaurant_settings ||= Restaurant::Settings.for(@pos_setting)
    end

    # The module is a FastFood company's (RestaurantHelper#restaurant_sidebar?):
    # any other company type is refused, a developer login included.
    def require_fast_food
      return if performed? || @pos_setting&.sys_type == 'FastFood'

      redirect_to dashboard_path, alert: 'Your system does not have this module'
    end

    # Migrations run per tenant database: a company whose database has not had
    # the restaurant migration yet gets this, not a missing-table error.
    def require_restaurant_tables
      return if performed? || (Restaurant::Order.table_exists? && Restaurant::Opening.table_exists?)

      redirect_to dashboard_path, alert: "Restaurant needs a database update on this company (its migrations have not run yet)."
    end

    def require_restaurant_enabled
      return if performed? || restaurant_settings.enabled?

      redirect_to restaurant_settings_path, alert: 'Restaurant is switched off. Turn it on here to use it.'
    end

    # Voiding a line the kitchen has, and cancelling an order: the module's
    # delete permission.
    def can_void?
      @module_permission.present? && check_can_delete(@module_permission)
    end

    def require_can_create
      return if check_can_create(@module_permission)

      redirect_back fallback_location: restaurant_root_path, alert: 'You are not authorized.'
    end

    def require_can_update
      return if check_can_update(@module_permission)

      redirect_back fallback_location: restaurant_root_path, alert: 'You are not authorized.'
    end

    # The customer SMS the order and sale screens send, when the template is
    # set and the customer has a number.
    def send_template_sms(template_key, customer)
      template = @pos_setting&.sms_templates.try(:[], template_key)
      phone = customer&.contact&.phone_with_comma
      send_sms(phone, template, '', '') if template.present? && phone.present?
    end
  end
end
