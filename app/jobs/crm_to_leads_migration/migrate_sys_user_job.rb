# frozen_string_literal: true

module CrmToLeadsMigration
  class MigrateSysUserJob < ApplicationJob
    queue_as :low

    retry_on StandardError, wait: :polynomially_longer, attempts: 5

    # rails_env: optional database.yml env so this job connects to the same DB as the coordinator (multi-database migration).
    def perform(sys_user_id, force_remigrate = false, rails_env = nil)
      force_remigrate = false if force_remigrate.nil?
      rails_env = rails_env.to_s.presence

      CrmToLeadsMigration::ConnectionSwitcher.with_env(rails_env) do
        result = CrmSysUserToLeadMigrator.call(sys_user_id, force: force_remigrate)
        Rails.logger.info(
          "[CrmToLeadsMigration] MigrateSysUserJob sys_user_id=#{sys_user_id} rails_env=#{rails_env.inspect} " \
          "status=#{result.status} lead_id=#{result.lead_id} message=#{result.message}"
        )
      end
    end
  end
end
