# frozen_string_literal: true

# Builds a new company's database (TenantProvisioner) for System Operator >
# New company. The page that queued it polls the build's status file.
#
# The `exports` queue, with CsvExportJob: work someone is watching a progress
# bar for that also takes the tenant lock (a local Sidekiq needs -q exports).
# Not `pdf`: waiting there for the lock, it held a slot invoice PDFs need.
#
# Keeps ActiveJobTenantLock (the default): the build points ActiveRecord at the
# new database, which is process-wide, so it must not overlap another job that
# reads a tenant. TenantProvisioner#run puts the connections back afterwards.
class TenantProvisionJob < ApplicationJob
  queue_as :exports

  # A failed build is reported on the page, which has a Retry button that
  # resumes from the failed step; an automatic retry would race it.
  sidekiq_options retry: false if respond_to?(:sidekiq_options)

  def perform(company_type)
    # The worker read database.yml at boot, before the company's entry was
    # appended.
    TenantRegistry.refresh!
    TenantProvisioner.new(company_type).run
  rescue StandardError => e
    # Already recorded on the status page by #run; logged here for Sidekiq.
    Rails.logger.error("[TenantProvisionJob] #{company_type}: #{e.class}: #{e.message}")
  end
end
