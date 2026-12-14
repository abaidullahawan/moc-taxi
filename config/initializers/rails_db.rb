# rails_db: database browser + SQL console, developer role only.
#
# The gem auto-mounts itself at /rails/db with no authentication by default,
# so the automatic mount is switched off here and routes.rb mounts it inside a
# Devise `authenticate` block. verify_access_proc repeats the check at the
# controller level in case the engine is ever mounted somewhere else.
#
# NOTE: rails_db always queries ActiveRecord::Base, i.e. the default database
# for Rails.env, not the tenant DB the user has switched to
# (ApplicationRecord.set_connection only re-points ApplicationRecord).
if defined?(RailsDb)
  RailsDb.setup do |config|
    config.enabled = true
    config.automatic_routes_mount = false
    config.verify_access_proc = proc { |controller| controller.current_user&.developer? }
  end
end
