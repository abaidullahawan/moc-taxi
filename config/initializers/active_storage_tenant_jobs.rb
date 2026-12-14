# Runs ActiveStorage's own jobs against the tenant that queued them.
#
# AnalyzeJob (after every upload) and PurgeJob (purge_later, and replacing an
# attachment) carry only the blob's GlobalID, "gid://.../ActiveStorage::Blob/119"
# -- no tenant. Sidekiq looked that id up in whatever database its previous job
# had connected to, and blob ids repeat across tenants. On 2026-10-08 the ews
# logo's PurgeJob found blob 119 in the main database -- an ews database backup
# -- and was only stopped because that blob was still attached; an unattached
# one would have been deleted, row and S3 file. Its AnalyzeJob analysed the main
# database's blob 120 instead of the logo.
#
# The tenant is taken when the job is queued: in a request that is the
# connection ApplicationRecord.set_connection chose (ActiveStorage shares
# ApplicationRecord's pool), in a job the tenant that job connected to.
module ActiveStorageTenantJob
  def self.prepended(base)
    base.attr_accessor :tenant_db
    base.before_enqueue { |job| job.tenant_db ||= ActiveStorage::Blob.connection_db_config.env_name }
  end

  def serialize
    super.merge('tenant_db' => tenant_db)
  end

  def deserialize(job_data)
    super
    self.tenant_db = job_data['tenant_db']
  end

  # The blob argument is looked up inside perform_now, before any perform
  # callback, so the switch has to happen here. Under ActiveJobTenantLock
  # (re-entrant), as every job that switches tenant is; the previous
  # connection is put back for the job after this one.
  def perform_now
    return super if tenant_db.blank?

    ActiveJobTenantLock::LOCK.synchronize do
      previous = ActiveRecord::Base.connection_db_config.env_name
      ActiveRecord::Base.establish_connection(tenant_db.to_sym)
      begin
        super
      ensure
        ActiveRecord::Base.establish_connection(previous.to_sym) if previous != tenant_db
      end
    end
  end
end

Rails.application.config.to_prepare do
  ActiveStorage::BaseJob.prepend(ActiveStorageTenantJob) unless ActiveStorage::BaseJob <= ActiveStorageTenantJob
end
