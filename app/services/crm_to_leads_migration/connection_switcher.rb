# frozen_string_literal: true

module CrmToLeadsMigration
  # Switches ActiveRecord to another entry in config/database.yml (by env name).
  # Used so Sidekiq jobs can migrate the correct DB even when the worker’s RAILS_ENV is different.
  module ConnectionSwitcher
    module_function

    # @param env_name [String, Symbol, nil] e.g. "development_batha_munshion"; nil = no switch (use current connection)
    def with_env(env_name)
      return yield if env_name.blank?

      name = env_name.to_s
      raise ArgumentError, "Invalid env name" if name.include?('..') || name.include?('/')

      unless database_env_names.include?(name)
        raise ArgumentError, "Unknown database env #{name.inspect}. Known: #{database_env_names.join(', ')}"
      end

      # Match ApplicationController#set_company_type (ApplicationRecord), not only ActiveRecord::Base.
      previous = ApplicationRecord.connection_db_config
      ApplicationRecord.establish_connection(name.to_sym)
      yield
    ensure
      ApplicationRecord.establish_connection(previous) if previous && env_name.present?
    end

    # Env keys from database.yml (excluding YAML merge anchors and test unless opted in).
    def database_env_names
      @database_env_names ||= begin
        keys = Rails.application.config.database_configuration.keys.map(&:to_s)
        keys.reject! { |k| %w[default default_prod].include?(k) }
        keys.reject! { |k| k == 'test' } if ENV['INCLUDE_TEST_DATABASE'].blank?
        keys.sort
      end
    end

    # @param only [String, nil] comma-separated list of env names; nil = all discoverable
    def filter_env_names(only)
      return database_env_names if only.blank?

      want = only.split(',').map(&:strip).reject(&:blank?)
      want.each do |e|
        raise ArgumentError, "Invalid ONLY_ENVS token: #{e.inspect}" if e.include?('..') || e.include?('/')
      end
      (database_env_names & want).sort
    end

    # production* entries in database.yml often use different credentials; skip on open-ended scans unless opted in.
    # Explicit ONLY_ENVS (non-blank) is treated as opt-in for those names, including production*.
    def apply_migration_scan_filters(env_names)
      envs = Array(env_names).dup
      skip_prod = ENV['INCLUDE_PRODUCTION_DATABASES'].blank? && ENV['ONLY_ENVS'].blank?
      envs.reject! { |e| e.to_s.start_with?('production') } if skip_prod
      envs
    end
  end
end
