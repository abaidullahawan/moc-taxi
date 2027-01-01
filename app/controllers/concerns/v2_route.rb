# frozen_string_literal: true

# Resolves a v2 route helper name to the page's one real URL.
#
#   v2_route("v2_#{d}_products_path")         # => "/products"
#   v2_route("edit_v2_#{d}_lead_path", lead)  # => "/leads/5/edit"
#   v2_route("v2_#{d}_order_inwards_path")    # => "/v2/pos/order_inwards"
#
# A page that has a plain route (config/routes.rb, the flattened_* block) is
# served ONLY there; its /v2/<type>/... twin is not routed and 404s. So the
# plain helper is used whenever it exists AND the plain URL reaches a v2
# controller for this verb. Otherwise the /v2 helper is used, because that
# page has no plain URL yet.
#
# The verb matters for the collection name, which is both the index (GET) and
# create (POST) URL: GET /products is the v2 index, but POST /products is the
# v1 create, so a v2 create form must pass `via: :post` to stay on
# /v2/<type>/products.
module V2Route
  extend ActiveSupport::Concern

  # PosSetting#sys_type → /v2/:namespace segment (and flattened v2_route targets).
  module Namespace
    module_function

    def from(sys_type)
      down = sys_type.to_s.strip.downcase.presence
      return if down.blank?
      # pos_setting_sys_type returns this when PosSetting#sys_type is unset — not a /v2/:type segment.
      return if down == 'munshionclick'

      down = 'mobileshop' if down == 'phoneshop'
      down = 'housingscheme' if down == 'hscheme'
      down
    end
  end

  included do
    helper_method :v2_route if respond_to?(:helper_method)
  end

  CACHE = Concurrent::Map.new

  # GET helpers that hit Taxi:: controllers but are still the canonical address.
  FLAT_TAXI_GET_ROUTES = %w[
    flattened_purchase_sale_details
    new_flattened_purchase_sale_detail
    flattened_purchase_sale_items
    flattened_sale_orders
    flattened_purchase_orders
  ].freeze

  def v2_route(name, *args, via: :get, **options)
    name  = name.to_s
    plain = name.sub(/(\A|_)v2_[a-z]+_/, '\1flattened_')

    target = name
    if plain != name && V2Route.plain_serves_v2?(plain, via)
      target = plain
    end
  unless respond_to?(target)
    return '#'
  end

    public_send(target, *args, **options)
  rescue ActionController::UrlGenerationError, NoMethodError
    '#'
  end

  # true when the named plain route exists and `via` on its path is dispatched
  # to a v2 controller. Cached per name+verb outside development, where
  # routes.rb can be reloaded under a warm cache.
  def self.plain_serves_v2?(helper, via)
    key = [helper.sub(/_(path|url)\z/, ''), via.to_s.upcase]
    return compute(*key) if Rails.env.development?

    CACHE.compute_if_absent(key) { compute(*key) }
  end

  def self.compute(route_name, verb)
    return true if FLAT_TAXI_GET_ROUTES.include?(route_name)

    if verb == 'POST'
      # Flat collection creates: POST /ledger_books -> v2#create (flat_member_slugs).
      route = Rails.application.routes.named_routes[route_name]
      return false unless route

      path = route.path.spec.to_s.sub('(.:format)', '')
      return false if path.include?(':')

      return Rails.application.routes.recognize_path(path, method: 'POST')[:controller].to_s.start_with?('v2/')
    end

    return false unless verb == 'GET'

    route = Rails.application.routes.named_routes[route_name]
    return false unless route

    path = route.path.spec.to_s.sub('(.:format)', '')
    # A constrained segment (sys_users' `id: /\d+/`, there so a v1 collection
    # action is not taken as an :id) will not match its own literal ":id";
    # recognise it with a value that does.
    path = path.gsub(/:(\w+)/) { route.requirements[$1.to_sym] ? '1' : $& }
    Rails.application.routes.recognize_path(path, method: verb)[:controller].to_s.start_with?('v2/')
  rescue ActionController::RoutingError
    false
  end
end
