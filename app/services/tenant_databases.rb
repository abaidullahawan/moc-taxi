# frozen_string_literal: true

# Runs a block against every tenant database of this RAILS_ENV (the
# database.yml entries named after it: production, production_atom, ...), one
# at a time, through CrmToLeadsMigration::ConnectionSwitcher.
#
# A tenant that raises is reported and the rest still run: one failing tenant
# stopping everything after it is how a db:migrate once left most of production
# behind. Returns the names that failed.
module TenantDatabases
  module_function

  # only: comma-separated database.yml names (ONLY_ENVS); default every tenant
  # of this environment.
  def each(only: ENV['ONLY_ENVS'], out: $stdout)
    switcher = CrmToLeadsMigration::ConnectionSwitcher
    names = switcher.filter_env_names(only)
    names = names.select { |n| n == Rails.env || n.start_with?("#{Rails.env}_") } if only.blank?

    names.each_with_object([]) do |name, failed|
      out.puts "== #{name}"
      switcher.with_env(name) { yield name }
    rescue StandardError => e
      failed << name
      out.puts "   FAILED #{e.class}: #{e.message}"
    end
  end
end
