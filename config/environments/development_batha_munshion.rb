# Tenant environment for the "batha_munshion" database.
#
# The app never *serves* in this environment - at runtime tenants are selected by
# ApplicationRecord.set_connection, which calls establish_connection(:development_batha_munshion).
# This file exists because BdBackupsController#import (and the deploy rake tasks)
# aim db:migrate at a tenant by shelling out with RAILS_ENV=development_batha_munshion.
#
# Without a matching file here Rails loads NO environment config for that run, so
# config.active_storage.service is never set and every model with has_one_attached
# raises "Missing Active Storage service name" before the first migration lands.
#
# Settings are identical to development; only config/database.yml differs.
require_relative 'development'
