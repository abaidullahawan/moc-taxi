class PaymentsAdjustmentJob < ActiveJob::Base
  queue_as :critical

  def perform(db_name, account_id)
    return unless account_id.present? && db_name.present?

    establish_connection_with_db(db_name)
    adjust_ledger_books(account_id)
  end

  private

  def establish_connection_with_db(db_name)
    ActiveRecord::Base.establish_connection("#{Rails.env}_#{db_name}".to_sym)
  end

  def adjust_ledger_books(account_id)
    ledger_books = Payment.where(account_id: account_id).order('created_at ASC')

    amount = 0
    ledger_books.each do |ledger|
      amount = update_ledger_remainings(ledger, amount)
    end
  end

  def update_ledger_remainings(ledger, current_amount)
    credit = ledger.credit.to_f
    debit = ledger.debit.to_f
    updated_amount = current_amount + credit - debit

    ledger.update_columns(amount: updated_amount)
    updated_amount
  end
end
