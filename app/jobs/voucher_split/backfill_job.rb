# frozen_string_literal: true

module VoucherSplit
  # Copies the legacy vouchers (purchase_sale_details + purchase_sale_items) into
  # the split Purchase / PurchaseReturn / Sale / SaleReturn tables on Sidekiq, and
  # then checks the copy: VoucherSplit::Backfill and VoucherSplit::Verify, the same
  # work as `bin/rails voucher_split:backfill` and `voucher_split:verify`.
  #
  #   VoucherSplit::BackfillJob.perform_later                            # every tenant of this RAILS_ENV
  #   VoucherSplit::BackfillJob.perform_later('production_atom')         # one tenant
  #   VoucherSplit::BackfillJob.perform_later('production_atom', true)   # dry run: rolled back
  #
  # Without a tenant it enqueues one job per tenant, so a tenant that fails is
  # retried on its own and does not hold the others up. The "low" queue runs one
  # job at a time (sidekiq-limit_fetch, config/initializers/sidekiq.rb), so the
  # tenants are copied one after another.
  #
  # Run it after db:migrate. Running it again is safe: the backfill skips what it
  # already copied, and each tenant is copied in one transaction. Copy the orders
  # (order_split:backfill) after it: they are checked against the copied invoices.
  class BackfillJob < ApplicationJob
    queue_as :low

    # A failed tenant was rolled back whole, so it can simply be tried again.
    retry_on StandardError, wait: :polynomially_longer, attempts: 3

    # Held on the tenant's database while it is copied, so a second run (a
    # duplicate job, another worker, the rake task) waits its turn rather than
    # copying alongside.
    LOCK = 'voucher_split_backfill'

    def perform(rails_env = nil, dry_run = false)
      dry_run = ActiveModel::Type::Boolean.new.cast(dry_run)
      return enqueue_every_tenant(dry_run) if rails_env.blank?

      # The tenant's own pool (TenantConnection), not a switch of
      # ApplicationRecord, which the other queues' jobs keep switching.
      TenantConnection.with(rails_env) do |conn|
        unless conn.select_value("SELECT GET_LOCK(#{conn.quote(LOCK)}, 0)").to_i == 1
          log rails_env, 'another copy is running on this database; skipped'
          next
        end

        begin
          copy(rails_env, conn, dry_run)
        rescue StandardError => e
          # The exception reported by ActiveJob does not say which tenant it was.
          log rails_env, "failed: #{e.class}: #{e.message.lines.first&.strip}", level: :error
          raise
        ensure
          conn.select_value("SELECT RELEASE_LOCK(#{conn.quote(LOCK)})")
        end
      end
    end

    private

    def enqueue_every_tenant(dry_run)
      tenants = CrmToLeadsMigration::ConnectionSwitcher.database_env_names
                                                        .select { |n| n == Rails.env || n.start_with?("#{Rails.env}_") }
      tenants.each { |name| self.class.perform_later(name, dry_run) }
      log Rails.env, "enqueued #{tenants.size} tenant(s): #{tenants.join(', ')}#{' (dry run)' if dry_run}"
    end

    def copy(rails_env, conn, dry_run)
      result = Backfill.new(connection: conn).run(dry_run: dry_run)
      copied = result[:counts].reject { |_, n| n.zero? }
      log rails_env, "#{dry_run ? 'would copy (dry run, rolled back)' : 'copied'}: " \
                     "#{copied.map { |step, n| "#{step} #{n}" }.join('; ').presence || 'nothing new'}"
      result[:notes].each { |note| log rails_env, "note: #{note}" }
      return if dry_run

      checks = Verify.new(connection: conn).run
      failed = checks.reject(&:ok)
      if failed.empty?
        log rails_env, "verified: all #{checks.size} checks pass"
      else
        failed.each do |r|
          log rails_env, "verify FAILED #{r.name}: legacy #{r.legacy}, copied #{r.copied}", level: :error
        end
      end
    end

    def log(rails_env, message, level: :info)
      Rails.logger.public_send(level, "[VoucherSplit::BackfillJob] #{rails_env}: #{message}")
    end
  end
end
