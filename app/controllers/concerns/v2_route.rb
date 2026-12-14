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

  included do
    helper_method :v2_route if respond_to?(:helper_method)
  end

  CACHE = Concurrent::Map.new

  def v2_route(name, *args, via: :get, **options)
    name  = name.to_s
    plain = name.sub(/(\A|_)v2_[a-z]+_/, '\1flattened_')

    target = plain != name && V2Route.plain_serves_v2?(plain, via) ? plain : name
    public_send(target, *args, **options)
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
