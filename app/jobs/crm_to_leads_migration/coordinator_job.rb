# frozen_string_literal: true

module CrmToLeadsMigration
  # Enqueues MigrateSysUserJob for each eligible SysUser id (batched enumeration only).
  class CoordinatorJob < ApplicationJob
    queue_as :low

    # scope for_crms_only → SysUser.where(for_crms: [true, false]) (legacy CRM rows)
    # Jobs run on Sidekiq queue "low" — check the "low" queue in Web UI, not "default".
    # force_remigrate: true — strip existing leads with migrated_from_sys_user_id then re-import (see FORCE_REMIGRATE).
    # rails_env: database.yml env name (e.g. development_batha_munshion). Passed through to each MigrateSysUserJob so Sidekiq uses the correct DB.
    def perform(scope: 'for_crms_only', from_id: 0, only_ids: nil, batch_size: 100, force_remigrate: false, rails_env: nil)
      force_remigrate = ActiveModel::Type::Boolean.new.cast(force_remigrate)
      rails_env = rails_env.to_s.presence

      ConnectionSwitcher.with_env(rails_env) do
        if only_ids.present?
          ids = CrmSysUserToLeadMigrator.normalize_id_list(only_ids)
          ids.each { |sys_user_id| MigrateSysUserJob.perform_later(sys_user_id, force_remigrate, rails_env) }
          Rails.logger.info(
            "[CrmToLeadsMigration] CoordinatorJob enqueued #{ids.size} jobs (ONLY_IDS) force=#{force_remigrate} rails_env=#{rails_env.inspect}"
          )
          return
        end

        rel = CrmSysUserToLeadMigrator.base_relation(scope)
        rel = rel.where('sys_users.id >= ?', from_id.to_i) if from_id.to_i.positive?

        eligible = rel.count
        Rails.logger.info(
          "[CrmToLeadsMigration] CoordinatorJob eligible_sys_users=#{eligible} scope=#{scope} from_id=#{from_id} " \
          "force=#{force_remigrate} rails_env=#{rails_env.inspect}"
        )

        bs = batch_size.to_i
        bs = 100 if bs <= 0
        bs = 1000 if bs > 1000

        count = 0
        rel.find_in_batches(batch_size: bs) do |batch|
          batch.each do |su|
            MigrateSysUserJob.perform_later(su.id, force_remigrate, rails_env)
            count += 1
          end
        end
        Rails.logger.info("[CrmToLeadsMigration] CoordinatorJob enqueued #{count} MigrateSysUserJob(s) on queue low")
      end
    end
  end
end
