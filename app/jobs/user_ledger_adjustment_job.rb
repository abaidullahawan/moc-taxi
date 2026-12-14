class UserLedgerAdjustmentJob < ActiveJob::Base
  queue_as :low

  # The party's running balances, worked out as everywhere else
  # (LedgerBook.recalculate_running_balances_for_sys_user!). This job used to
  # walk them itself from 0, leaving out the opening balance, with no
  # tie-break for entries at the same time, writing a balance on the
  # max-threshold rows and leaving the party's own balance alone.
  def perform(db_name, sys_user_id)
    return unless sys_user_id.present? && db_name.present?

    ActiveRecord::Base.establish_connection("#{Rails.env}_#{db_name}".to_sym)
    LedgerBook.recalculate_running_balances_for_sys_user!(sys_user_id)
  end
end
