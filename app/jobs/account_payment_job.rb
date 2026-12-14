class AccountPaymentJob < ActiveJob::Base
  queue_as :default
  def perform(db_name,account_id)
    return unless account_id.present?
    ActiveRecord::Base.establish_connection "#{Rails.env}_#{db_name}".to_sym
    # unscope: the Sale and Purchase accounts are left out of Account's default scope.
    account = Account.unscope(where: :id).find_by(id: account_id)
    # Every payment's running balance, in the order the account statement reads
    # them, and the account's balance. Only the newest 100 used to be walked,
    # by id, so a backdated payment's balance disagreed with the statement.
    account&.recalculate_running_balances!
    CashInHand.refresh!
  end #def perfom end

end
# balance=0
# Payment.where(account_id: account.id).each do |lb|
#   balance=balance+lb.credit.to_f-lb.debit.to_f
#   if lb.amount!=balance
#     lb.amount=balance
#     lb.save!
#   end #if end
# end  #Payment Loop end
# account.update(amount:balance)
