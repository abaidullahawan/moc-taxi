# frozen_string_literal: true

# The balance jobs a save sets off: UserLedgerBookJob (the party's running
# balances), AccountPaymentJob (the account's), SalaryDetailJob (the staff's)
# and PaymentBalanceJob (cash in hand, the navbar's AB).
#
# They run in Sidekiq, on its own connection, and read what the request wrote.
# They used to be queued from inside the request's transaction, so a job could
# start before the commit and work from the old rows: an edited entry and every
# one after it kept their old running balances, and AccountPaymentJob waited on
# the request's lock on the account, then wrote the account's old amount over
# the new one -- until someone pressed the refresh icon.
#
# So an action only notes what needs recomputing (#queue_balance_jobs), and the
# jobs are queued once it has finished, after any transaction it opened has
# committed: each party, account and staff once, cash in hand once. A save that
# rolled back still queues them; they only recompute, so that does no harm.
module QueuesBalanceJobs
  extend ActiveSupport::Concern

  included do
    around_action :enqueue_queued_balance_jobs
  end

  private

  def queue_balance_jobs(sys_user_ids: [], account_ids: [], staff_ids: [])
    queued = (@queued_balance_jobs ||= { users: Set.new, accounts: Set.new, staff: Set.new })
    queued[:users].merge(Array(sys_user_ids).compact)
    queued[:accounts].merge(Array(account_ids).compact)
    queued[:staff].merge(Array(staff_ids).compact)
  end

  def enqueue_queued_balance_jobs
    yield
  ensure
    queued = @queued_balance_jobs
    @queued_balance_jobs = nil
    company_type = current_user&.superAdmin&.company_type
    if queued && company_type
      queued[:users].each { |id| UserLedgerBookJob.perform_later(company_type, id) }
      queued[:accounts].each { |id| AccountPaymentJob.perform_later(company_type, id) }
      queued[:staff].each { |id| SalaryDetailJob.perform_later(company_type, id) }
      PaymentBalanceJob.perform_later(company_type)
    end
  end
end
