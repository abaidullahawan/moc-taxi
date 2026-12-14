# frozen_string_literal: true

# A month's loss carried into the next month on the Product Report: the
# "Add loss to <month> expense" button under its totals
# (ReportsController#carry_product_report_loss).
#
# A report line only. A real Expense would book a Payment out of a cash or
# bank account (ExpenseEntry#modify_account_balance), though no money left, so
# this stays off the Expenses list, the ledgers and every account balance. The
# Product Report takes it off the next month's profit as "Loss from <month>",
# under Expense (ProductReportHelper#product_report_figures).
#
# loss_month is the 1st of the month that made the loss, added_on the 1st of
# the month after, where it is deducted. One row per loss month.
class CarriedLoss < ApplicationRecord
  has_paper_trail ignore: [:updated_at]

  # How the report's cost line starts (#label); the net profit note names
  # such a line by it (ProductReportHelper#product_report_net_note).
  LABEL_PREFIX = 'Loss from '

  belongs_to :user, optional: true

  before_validation :set_added_on

  validates :loss_month, presence: true, uniqueness: true
  validates :amount, numericality: { greater_than: 0 }

  # The carried losses a report over +period+ takes off its profit: those
  # added to the month its From date is in, or to a later month inside it,
  # whose loss month lies wholly before that From month. So 15 Jan - 31 Jan
  # counts December's loss (added on 1 Jan) as 1 Jan - 31 Jan does; each
  # report starting in January counts it. A range that reaches back into
  # the loss month (1 Dec - 31 Jan, a whole year) already holds that month's
  # loss in its own figures, so counting the carried line too would take it
  # off twice.
  scope :counted_in, lambda { |period|
    from_month = period.begin.to_date.beginning_of_month
    where(added_on: from_month..period.end.to_date).where(loss_month: ...from_month)
  }

  # "Loss from October 2026", the line's label on the report.
  def label
    "#{LABEL_PREFIX}#{loss_month.strftime('%B %Y')}"
  end

  private

  def set_added_on
    return if loss_month.blank?

    self.loss_month = loss_month.beginning_of_month
    self.added_on = loss_month.next_month
  end
end
