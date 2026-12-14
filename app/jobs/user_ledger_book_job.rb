class UserLedgerBookJob < ActiveJob::Base
 queue_as :default
  # The party's running balances and balance, as the ledger page's recompute
  # works them out (LedgerBook.recalculate_running_balances_for_sys_user!). This
  # job used to do its own sum, which left out the party's opening balance,
  # covered only the newest 100 entries, and had no tie-break for entries with
  # the same time; it also re-saved each entry, so a party past its credit limit
  # failed the job.
  def perform(db_name,sys_user_id)
    return unless sys_user_id.present?
    ActiveRecord::Base.establish_connection "#{Rails.env}_#{db_name}".to_sym

    LedgerBook.recalculate_running_balances_for_sys_user!(sys_user_id)
  end
end
