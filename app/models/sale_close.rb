class SaleClose < ApplicationRecord
  after_create :modify_account_balance
  after_update :modify_account_balance
  before_create :calculate_balance
  before_update :calculate_balance
  belongs_to :account
  has_one :payment, as: :paymentable, dependent: :destroy

  enum data_type: {
    credit: 'credit',
    debit: 'debit'
  }, _prefix: true

  def modify_account_balance
    if payment.present?
      payment.update(account_id: account_id, credit: credit.to_i, debit: debit.to_i)
    else
      build_payment(account_id: account_id, debit: debit.to_i, credit: credit.to_i)
    end
  end

  def calculate_balance
    self.balance = credit.to_i - debit.to_i
  end
end
