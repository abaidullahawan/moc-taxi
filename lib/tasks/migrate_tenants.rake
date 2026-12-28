# frozen_string_literal: true

namespace :db do
  desc 'Run pending migrations on every database.yml entry for this RAILS_ENV (e.g. development + development_taxi)'
  task migrate_tenants: :environment do
    failed = TenantDatabases.each do |name|
      context = ActiveRecord::Base.connection.migration_context
      pending = context.migrations.map(&:version) - context.get_all_versions.map(&:to_i)
      next if pending.empty?

      puts "   #{pending.size} pending migration(s)"
      context.migrate
      Maintenance.reset_column_information if defined?(Maintenance)
    end

    abort "Failed tenants: #{failed.join(', ')}" if failed.any?

    puts 'All tenant databases migrated.'
  end
end