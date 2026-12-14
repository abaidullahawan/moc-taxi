# Be sure to restart your server when you modify this file.

# Version of your assets, change this if you want to expire all your assets.
Rails.application.config.assets.version = '1.0'

# Sprockets' cache lives in tmp/assets_cache, not sprockets-rails' default
# tmp/cache/assets. tmp/cache is shared by every release (a Capistrano linked
# dir), and a release whose Rails.cache was the whole of tmp/cache deletes
# everything in it on each tenant switch (Rails.cache.clear in
# ApplicationRecord.set_connection). The release still serving during a deploy
# is such a one, so it kept removing the asset cache under the new release's
# assets:precompile (Errno::ENOENT, 2026-11-19 and 2026-11-26). Out of
# tmp/cache, nothing clears it. Registered after sprockets-rails' own block, so
# it replaces that cache.
Rails.application.config.assets.configure do |env|
  env.cache = Sprockets::Cache::FileStore.new(
    Rails.root.join('tmp', 'assets_cache').to_s,
    Rails.application.config.assets.cache_limit,
    env.logger
  )
end

# Add additional assets to the asset load path
# Rails.application.config.assets.paths << Emoji.images_path

# Precompile additional assets.
# application.js, application.css, and all non-JS/CSS in app/assets folder are already added.
Rails.application.config.assets.precompile += %w( choosen.js )
# Landing page styles — the home layout links this directly rather than
# pulling in the full application.css ERP bundle.
Rails.application.config.assets.precompile += %w( landing_v2.css )
Rails.application.config.assets.precompile += %w( hover.js )
Rails.application.config.assets.precompile += %w( JameelNooriNastaleeqKasheeda.ttf )

# Tailwind (incremental migration). Built by `npm run tw:build` from
# app/assets/tailwind/application.tailwind.css into app/assets/builds/.
#
# Kept out of app/assets/stylesheets/ on purpose: application.scss uses
# `require_tree .`, which would otherwise bundle Tailwind into application.css
# and apply it to every page. Only layouts that explicitly link "tailwind"
# get it.
Rails.application.config.assets.paths << Rails.root.join('app/assets/builds')
Rails.application.config.assets.precompile += %w( tailwind.css )
# Landing page build (includes preflight — that page loads no Bootstrap).
Rails.application.config.assets.precompile += %w( landing_tailwind.css )
# Devise sign-in build (same reasoning: layouts/auth.html.erb loads no Bootstrap).
Rails.application.config.assets.precompile += %w( auth_tailwind.css )
# Tailwind POS dashboard CSS build. Served by layouts/application.html.erb when
# tailwind_shell? is true; that branch loads neither Bootstrap nor jQuery.
#
# The scripts that go with it (dashboard_ui, dashboard_compat, crm_scaffold, the
# v2_*_analytics set, settings_workspace, ...) were listed here by hand. They
# are now picked up from app/assets/dashboard/ by the glob further down, so
# adding a script to that directory is all that is needed.
Rails.application.config.assets.precompile += %w( dashboard_tailwind.css )

# Landing page scroll animation: GSAP + ScrollTrigger (vendored) and the
# landing-only motion script.
#
# These live in app/assets/landing/, NOT app/assets/javascripts/, for the same
# reason the Tailwind source sits outside app/assets/stylesheets: application.js
# ends with `require_tree .`, which would otherwise bundle all 116KB of GSAP
# into the ERP javascript served on every page of the app.
Rails.application.config.assets.paths << Rails.root.join('app/assets/landing')

# Isolated dashboard behaviour script. Same reasoning as app/assets/landing:
# application.js ends with `require_tree .`, so keeping this outside
# app/assets/javascripts stops it being bundled into every ERP page.
Rails.application.config.assets.paths << Rails.root.join('app/assets/dashboard')

# Every script in app/assets/dashboard/ is precompiled, rather than each one
# being named by hand above.
#
# The named list is easy to fall out of step with: a script is added to the
# directory and linked from a layout, the matching line here is forgotten, and
# the page 500s with AssetNotPrecompiledError — in production, where the missing
# entry is fatal rather than merely slow. That is exactly how
# v2_accounts_analytics.js broke. This directory holds standalone,
# directly-linked scripts by definition (that is why it exists outside
# app/assets/javascripts), so "all of them" is the correct rule and cannot drift.
#
# A Proc (not Dir[] at boot): Dir is snapshotted when the initializer loads, so
# a script created after boot — sticky_notes.js mid-session — is missing from
# the list until restart and raises AssetNotPrecompiledError on the next hit.
# The Proc is evaluated when Sprockets checks the asset, so new files count as
# soon as they exist on disk.
#
# Note this only affects which assets are BUILT / allowed, not which are sent:
# each page still links the one script it needs.
dashboard_assets = Rails.root.join('app/assets/dashboard').to_s
Rails.application.config.assets.precompile << lambda { |logical_path, filename|
  filename.to_s.start_with?(dashboard_assets) && logical_path.end_with?('.js')
}

Rails.application.config.assets.precompile += %w(
  gsap.min.js
  scroll_trigger.min.js
  landing_motion.js
)
