# frozen_string_literal: true

# When two threads resolve Sprockets assets at once — common in development when
# a page loads application.js in the layout while the browser fetches
# /service-worker.js (layouts/shared/_pwa_head registers it on every visit) —
# the pipeline can raise "can't replace hash during iteration". Production
# serves digests from the manifest and rarely compiles concurrently.
if defined?(Sprockets::Rails::Helper)
  module SprocketsRailsReentrancyGuard
    # Monitor (not Mutex): asset_path -> compute_asset_path -> resolve_asset
    # re-enters the same thread while resolving one logical asset.
    LOCK = Monitor.new

    def compute_asset_path(path, options = {})
      LOCK.synchronize { super }
    end

    def resolve_asset
      LOCK.synchronize { super }
    end
  end

  ActiveSupport.on_load(:action_view) do
    Sprockets::Rails::Helper.prepend(SprocketsRailsReentrancyGuard)
  end
end