class ExpenseEntry < ApplicationRecord
  belongs_to :expenseable, polymorphic: true, optional:true
  belongs_to :purchase_sale_detail, -> { includes(:expense_entries).where(expense_entries: { expenseable: 'PurchaseSaleDetail' }) }, foreign_key: :expenseable_id, optional:true
  belongs_to :purchase, -> { includes(:expense_entries).where(expense_entries: { expenseable: 'Purchase' }) }, foreign_key: :expenseable_id, optional: true
  belongs_to :sale, -> { includes(:expense_entries).where(expense_entries: { expenseable: 'Sale' }) }, foreign_key: :expenseable_id, optional: true

  belongs_to :expense, optional: true
  belongs_to :expense_type
  belongs_to :account
  belongs_to :supplier, class_name: 'SysUser', optional: true
  has_many :payment, as: :paymentable, dependent: :destroy
  before_create :check_max_expense
  after_create :modify_account_balance
  after_update :modify_account_balance
  has_paper_trail ignore: [:updated_at]

  after_initialize :apply_default_line_comment, if: :new_record?

  # `amount` is the debit side, `credit` the credit side; a line is one amount
  # on one of them.
  #
  # There were no validations here, so a line saved with "abc" (cast to 0.0),
  # a negative, or nothing at all. That matters more than on the voucher form:
  # modify_account_balance turns this row into a Payment, which is what the
  # expense summary counts, so a junk line goes straight into the ledger.
  #
  # MAX_AMOUNT is the column limit: amount is decimal(10,0) and credit
  # decimal(15,5), so the tighter of the two bounds both.
  MAX_AMOUNT = 9_999_999_999

  validates :amount, :credit,
            numericality: {
              greater_than_or_equal_to: 0,
              less_than_or_equal_to: MAX_AMOUNT,
              allow_nil: true
            }

  validate :exactly_one_side_present

  def check_max_expense
    max_permit = PosSetting&.last&.extra_settings&.try(:[], 'max_expense')
    return unless max_permit.present?

    rupees = credit.present? ? credit.to_f : amount.to_f
    create_max_expense if max_permit < rupees
  end

  def modify_account_balance
    return if max_amount.present? || max_credit.present? || !account_id?

    if payment.present?
      payment.update_all(account_id: account_id, credit: credit.to_f, debit: amount.to_f,
                         comment: 'Edited Expense', created_at: created_at)
    else
      payment.create(account_id: account_id, debit: amount.to_f, credit: credit.to_f, comment: 'Expense', created_at: created_at)
    end
  end

  private

  def apply_default_line_comment
    return if comment.present?

    voucher = expenseable if expenseable.is_a?(PurchaseSaleDetail)
    voucher ||= purchase_sale_detail if purchase_sale_detail.present?
    return unless voucher

    num = voucher.id.presence || PurchaseSaleDetail.next_voucher_number
    self.comment = "Voucher ##{num}"
  end

  # Exactly one of amount (debit) / credit carries the value. Both is
  # ambiguous for the ledger; neither is the 0.00 line that shows up on the
  # expense summary as money while representing nothing.
  #
  # Skipped when max_amount / max_credit is set: check_max_expense caps an
  # over-limit entry by moving the figure into those columns and zeroing the
  # live one, so a capped row is legitimately 0 on both sides and must stay
  # editable. That callback is before_create, i.e. after this validation, so
  # it never trips on the initial save either.
  def exactly_one_side_present
    return if max_amount.present? || max_credit.present?

    has_debit  = amount.to_f.positive?
    has_credit = credit.to_f.positive?

    return if has_debit ^ has_credit

    if has_debit && has_credit
      errors.add(:base, 'Enter either a debit or a credit, not both')
    else
      errors.add(:base, 'Enter an amount greater than zero')
    end
  end

  def create_max_expense
    if credit.present?
      self.max_credit = credit
      self.credit = 0
      expense.update_columns(credit: expense.credit.to_f - max_credit.to_f)
    else
      self.max_amount = amount
      self.amount = 0
      expense.update_columns(expense: expense.expense.to_f - max_amount.to_f)
    end
  end
end
