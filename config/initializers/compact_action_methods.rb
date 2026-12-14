# Rails 7.1 builds each controller's action_methods as
#   (every public method name, ~27k here because of the route helpers) - helper_names
# and memoizes the result. A Ruby Hash never shrinks when keys are deleted, so
# each memoized Set keeps a table sized for ~27k entries while holding ~100
# names: ~0.9 MB per controller, ~1.1 GB over our 1,317 controllers. Production
# eager loading computes all of them at boot, in every Passenger worker and in
# Sidekiq. Rebuilding the Set from its contents gives it a table of its real
# size; the names are unchanged.
module CompactActionMethods
  def action_methods
    @action_methods ||= Set.new(super.to_a)
  end
end

AbstractController::UrlFor::ClassMethods.prepend(CompactActionMethods)

# ...and don't compute them at boot at all. AbstractController.eager_load!
# calls `action_methods` on every controller, and with 18k routes each call
# walks ~27k public methods: measured on production 2026-11-17 at 189s of the
# 215s boot (43s without it). The boot outlasts Cloudflare's 100s limit, so
# every deploy, and every Passenger worker respawn without a live preloader,
# showed visitors a 524 for 3-6 minutes.
#
# Skipping it only makes the computation lazy: AbstractController::Base#process
# still calls action_methods on a controller's first request in each process
# (~170ms on production, once), and the result is memoized as before.
module LazyActionMethods
  def eager_load!
    nil
  end
end

AbstractController::Base.singleton_class.prepend(LazyActionMethods)
