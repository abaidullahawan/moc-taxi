class PaymentBalanceJob < ActiveJob::Base
  queue_as :default
  def perform(db_name)
    ActiveRecord::Base.establish_connection "#{Rails.env}_#{db_name}".to_sym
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
