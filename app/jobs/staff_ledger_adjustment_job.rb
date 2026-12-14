class StaffLedgerAdjustmentJob < ActiveJob::Base
  queue_as :critical

  def perform(db_name, staff_id)
    return unless staff_id.present? && db_name.present?

    establish_connection_with_db(db_name)
    adjust_ledger_books(staff_id)
  end

  private

  def establish_connection_with_db(db_name)
    ActiveRecord::Base.establish_connection("#{Rails.env}_#{db_name}".to_sym)
  end

  def adjust_ledger_books(staff_id)
    ledger_books = StaffLedgerBook.where(staff_id: staff_id).order('created_at ASC')

    balance = 0
    ledger_books.each do |ledger|
      balance = update_ledger_remainings(ledger, balance)
    end
  end

  def update_ledger_remainings(ledger, current_balance)
    credit = ledger.credit.to_f
    debit = ledger.debit.to_f
    updated_balance = current_balance + credit - debit

    ledger.update_columns(balance: updated_balance)
    updated_balance
  end
end
