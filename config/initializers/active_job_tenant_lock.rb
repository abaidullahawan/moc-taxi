# One job at a time per process.
#
# Jobs pick their tenant with ActiveRecord::Base.establish_connection, which
# rebinds the connection pool for EVERY thread in the process (see the warning
# on ApplicationRecord.set_connection). Sidekiq runs jobs on many threads, so a
# second job switching to another company mid-way through the first would
# point the first at the wrong database: a PDF for one company could render
# rows from another's.
#
# ApplicationRecord's note says Sidekiq "must stay at :concurrency: 1", but
# config/sidekiq.yml runs 25 in production. Rather than rely on that config,
# every ActiveJob (including mail delivered with deliver_later) runs under this
# lock, so jobs never overlap within a process. A Monitor rather than a Mutex:
# it is re-entrant, so a job that calls another with perform_now does not
# deadlock on itself.
#
# A job that never touches the database -- PdfExportJob running wkhtmltopdf on
# HTML the request already rendered -- declares `self.tenant_lock = false`
# and runs alongside the rest. Otherwise a PDF the user is waiting on would
# queue behind whatever long job holds the lock.
module ActiveJobTenantLock
  LOCK = Monitor.new

  extend ActiveSupport::Concern

  included do
    class_attribute :tenant_lock, instance_writer: false, default: true

    around_perform do |job, block|
      # Pick up a database.yml that System Operator > New/Manage company
      # changed since this worker last read it, before the job connects to a
      # tenant by name (one stat when nothing changed).
      TenantRegistry.refresh!
      job.tenant_lock ? ActiveJobTenantLock::LOCK.synchronize { block.call } : block.call
    end
  end
end

ActiveSupport.on_load(:active_job) { include ActiveJobTenantLock }
