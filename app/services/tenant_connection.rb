# frozen_string_literal: true

# A connection to one tenant's database (a database.yml entry) from a pool of
# its own, for background jobs that work on a tenant's data in bulk.
#
# CrmToLeadsMigration::ConnectionSwitcher points ApplicationRecord at the
# tenant instead, which is process-wide: every other job in the same Sidekiq
# process switches it too, for its own tenant, while the bulk work runs. A pool
# per tenant is untouched by that, so work given this connection stays on its
# tenant's database however the rest of the process moves.
#
#   TenantConnection.with('production_atom') { |conn| conn.select_value('SELECT 1') }
module TenantConnection
  module_function

  def with(env_name)
    name = env_name.to_s
    unless CrmToLeadsMigration::ConnectionSwitcher.database_env_names.include?(name)
      raise ArgumentError, "Unknown database env #{name.inspect}"
    end

    holder = pool_class(name)
    holder.establish_connection(name.to_sym)
    holder.connection_pool.with_connection { |conn| yield conn }
  ensure
    holder&.remove_connection
  end

  # An abstract model per tenant, named after it: ActiveRecord keys a pool by
  # its owner class, so each tenant gets a pool of its own.
  def pool_class(name)
    const = "Pool#{name.camelize}"
    return const_get(const, false) if const_defined?(const, false)

    const_set(const, Class.new(ActiveRecord::Base) { self.abstract_class = true })
  end
end
