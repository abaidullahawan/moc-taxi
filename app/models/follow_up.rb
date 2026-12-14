# frozen_string_literal: true

class FollowUp < ApplicationRecord
  acts_as_paranoid
  has_paper_trail ignore: [:updated_at]

  belongs_to :assigned_user, class_name: :User, optional: true, foreign_key: :assigned_to_id
  belongs_to :user, optional: true, foreign_key: :created_by
  belongs_to :followable, polymorphic: true
  belongs_to :task_type, optional: true

  enum priority: {
    low: 'Low',
    medium: 'Medium',
    high: 'High'
  }, _prefix: true

  enum reminder_type: {
    crms: 'CRM',
    leads: 'Lead',
    expense_vouchers: 'ExpenseVoucher',
    expenses: 'Expense',
    orders: 'Order',
    purchase_sale_details: 'PurchaseSaleDetail',
    sale_deals: 'SaleDeal',
    order_sales: 'Order',
    order_purchases: 'Order',
    contracts: 'Contract',
    payments: 'Payment',
    ledger_books: 'LedgerBook',
    staff_ledger_books: 'StaffLedgerBook',
    # The split vouchers. The key is the voucher list's table name, which is
    # what follow_up_reminder_detail_path turns into the voucher's page.
    purchases: 'Purchase',
    sales_invoices: 'Sale',
    sale_returns: 'SaleReturn',
    purchase_returns: 'PurchaseReturn',
    # Damage / Settlement: one Settlement model, but a distinct value per list
    # so a stored reminder maps back to the right page.
    sale_settlements: 'SaleSettlement',
    purchase_settlements: 'PurchaseSettlement'
  }, _prefix: true
end
