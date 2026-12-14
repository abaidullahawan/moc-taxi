# frozen_string_literal: true

# The navbar's AB figure (PosSetting#cash_in_hand): what is payable less what
# is receivable, from party and staff balances and the sale, purchase,
# expense, investment, loan and sale-close totals, on the database the caller
# is connected to.
#
# PaymentBalanceJob and AccountPaymentJob each kept a copy of this, and
# PaymentBalanceJob's left loans out, so AB changed with whichever had run
# last -- about a minute after any voucher or order was saved.
module CashInHand
  module_function

  def refresh!
    pos_setting = PosSetting.last
    return unless pos_setting

    pos_setting.update(cash_in_hand: payable.to_i - receivable(pos_setting).to_i)
  end

  def payable
    SysUser.where('balance > 0').sum(:balance) +
      Staff.where('balance>0').where(deleted: false).sum(:balance) +
      SaleItem.joins(:product).where(kind: 'Sale').sum(:total_sale_price) +
      Investment.sum(:credit) + loans_sum(:credit) + ExpenseEntry.sum(:credit) + SaleClose.sum(:credit)
  end

  def receivable(pos_setting)
    SysUser.where('balance < 0').sum(:balance).abs +
      Staff.where('balance<0').where(deleted: false).sum(:balance).abs +
      ExpenseEntry.sum(:amount) + Investment.sum(:debit) + salary_detail_total(pos_setting) + credit_salary +
      SaleClose.sum(:debit) + SaleReturnItem.joins(:product).where(kind: 'SaleReturn').sum(:total_sale_price) +
      Sale.where(kind: 'Sale').where.not(discount_price: [nil, 0]).sum(:discount_price) +
      Sale.where(kind: 'Sale').where.not(vat: [nil, 0]).sum(:vat) +
      PurchaseItem.joins(:item).where(kind: 'Purchase').sum(:total_cost_price) +
      PurchaseItem.joins(:product).where(kind: 'Purchase').sum(:total_cost_price) +
      loans_sum(:debit)
  end

  # Tenant schemas differ; a database without loans has none to count.
  def loans_sum(column)
    Loan.table_exists? ? Loan.sum(column) : 0
  end

  def salary_detail_total(pos_setting)
    paid = SalaryDetail.joins(staff: :department).where(comment: ['Payment Credit', nil])
    departments = %w[batha Factory].include?(pos_setting.sys_type) ? 'departments.id>=4' : 'departments.id=4'
    paid.where.not(departments).sum(:amount) +
      paid.where('khakar_credit>0').where.not('departments.id=4').sum(:khakar_credit)
  end

  def credit_salary
    SalaryDetail.joins(:staff).where('amount>0').outside_vouchers.where(daily_book_id: nil)
                .where.not(id: Payment.where(paymentable_type: 'SalaryDetail').pluck(:paymentable_id))
                .sum(:amount).to_f
  end
end
