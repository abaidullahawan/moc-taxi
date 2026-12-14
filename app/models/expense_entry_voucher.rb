class ExpenseEntryVoucher < ApplicationRecord
  acts_as_paranoid

  belongs_to :expenseable, polymorphic: true, optional:true
  belongs_to :expense_voucher
  belongs_to :expense_type

  # A voucher line is one amount on one side of the ledger.
  #
  # There were no validations at all here, so the form's `required: true` was
  # the only guard and it checks nothing about the value. Everything saved:
  # a negative credit, a zero, both sides at once, neither side, and "abc"
  # (which type-casts to 0.0 and reaches the column silently). That is where
  # the 0.0 rows come from, and they flow straight into the expense analytics
  # as committed money.
  #
  # MAX is a column limit, not a business rule: credit/debit are
  # decimal(15,2), so anything at or above 10^13 overflows the column and
  # MySQL either truncates it or raises, depending on strict mode.
  MAX_AMOUNT = 9_999_999_999_999.99

  validates :credit, :debit,
            numericality: {
              greater_than_or_equal_to: 0,
              less_than_or_equal_to: MAX_AMOUNT,
              allow_nil: true
            }

  validate :exactly_one_side_present

  private

  # Exactly one of credit/debit carries the amount. A line with both is
  # ambiguous (the analytics would count it on both sides of the ledger), and
  # a line with neither is the 0.0 row that looks like a real commitment on
  # the expense summary while representing nothing.
  #
  # Blank and zero are treated alike: the form posts "" for the side it is not
  # showing, and 0 for a field the user tabbed through without filling in.
  def exactly_one_side_present
    has_credit = credit.to_f.positive?
    has_debit  = debit.to_f.positive?

    return if has_credit ^ has_debit

    if has_credit && has_debit
      errors.add(:base, 'Enter either a credit or a debit, not both')
    else
      errors.add(:base, 'Enter an amount greater than zero')
    end
  end
end
