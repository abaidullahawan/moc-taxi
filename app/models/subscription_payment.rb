# frozen_string_literal: true

# One month's INVOICE for a tenant's platform subscription.
#
#   invoice_number = human-facing document number (INV-<year>-<seq>), assigned once
#   issued_on      = invoice date; due_on = when payment is expected
#   amount         = the charge due for the month
#   amount_paid    = cumulative received (sum of payments_log)
#   payments_log   = each installment: { amount, on, method, reference }
#
# Access (Subscription#expires_on) and billing are deliberately separate: the
# operator can extend access for a month while it stays unpaid/partly paid, so a
# tenant can owe a balance while still using the system. Status and balance are
# derived from amount vs amount_paid — supporting full, partial and installment
# payments. Lives in the central DB (pins its own connection, like Subscription).
class SubscriptionPayment < ApplicationRecord
  establish_connection "#{Rails.env}".to_sym

  belongs_to :subscription

  # How long a tenant has to settle an invoice once it is issued.
  PAYMENT_TERMS_DAYS = 15

  validates :period, presence: true, uniqueness: { scope: :subscription_id, message: 'already has a bill for this month' }
  validates :amount, numericality: { greater_than_or_equal_to: 0 }

  before_validation :assign_invoice_defaults, on: :create

  scope :chronological, -> { order(period: :asc) }
  scope :outstanding,   -> { where('amount > amount_paid') }
  scope :paid,          -> { where('amount > 0 AND amount_paid >= amount') }
  scope :unpaid,        -> { where('amount > amount_paid') }
  scope :recent_first,  -> { order(issued_on: :desc, period: :desc, id: :desc) }

  # --- installment log (array of { 'amount', 'on', 'method', 'reference' }) ---
  def log
    payments_log || []
  end

  # --- derived status ---------------------------------------------------------
  def paid?;     amount.to_f.positive? && amount_paid.to_f >= amount.to_f; end
  def partial?;  amount_paid.to_f.positive? && amount_paid.to_f < amount.to_f; end
  def unpaid?;   amount_paid.to_f <= 0; end
  def balance;   [amount.to_f - amount_paid.to_f, 0].max; end
  def overpaid?; amount_paid.to_f > amount.to_f; end

  # Past its due date with money still owing. Falls back to the billing month
  # for legacy rows that predate due_on.
  def overdue?
    return false if paid?

    deadline = due_on || period&.end_of_month
    deadline.present? && deadline < Date.current
  end

  def days_overdue
    return 0 unless overdue?

    (Date.current - (due_on || period.end_of_month)).to_i
  end

  def status_label
    return 'Paid'    if paid?
    return 'Partial' if partial?
    overdue? ? 'Overdue' : 'Due'
  end

  # Coarse paid/unpaid split used by the invoice list filters. A partly-paid
  # invoice still carries a balance, so it counts as unpaid here.
  def payment_state
    paid? ? 'paid' : 'unpaid'
  end

  # --- invoice document -------------------------------------------------------
  # Display number; legacy rows without one fall back to their id.
  def invoice_no
    invoice_number.presence || "INV-#{id}"
  end

  def invoice_date
    issued_on || period
  end

  def due_date
    due_on || period&.end_of_month
  end

  # bootstrap contextual suffix for badges/text
  def status_class
    return 'success' if paid?
    return 'info'    if partial?
    overdue? ? 'danger' : 'warning'
  end

  def month_label
    period&.strftime('%B %Y')
  end

  # --- recording payments -----------------------------------------------------
  # Record an installment (partial or full). Ignores non-positive amounts.
  def add_payment!(amount:, on: Date.current, method: nil, reference: nil)
    amt = amount.to_f
    return false if amt <= 0

    self.payments_log = log + [{
      'amount'    => amt,
      'on'        => (on.presence || Date.current).to_s,
      'method'    => method.presence,
      'reference' => reference.presence
    }]
    recompute_paid
    save!
  end

  # Remove the installment at +index+ (for corrections) and re-total.
  def remove_payment!(index)
    entries = log.dup
    return false unless entries[index]

    entries.delete_at(index)
    self.payments_log = entries
    recompute_paid
    save!
  end

  # Total received beyond the charge (0 unless someone recorded too much).
  def overpaid_by
    [amount_paid.to_f - amount.to_f, 0].max
  end

  # Pay off whatever balance remains in one installment.
  def settle!(on: Date.current, method: nil, reference: nil)
    add_payment!(amount: balance, on: on, method: method, reference: reference)
  end

  private

  def recompute_paid
    self.amount_paid = log.sum { |e| e['amount'].to_f }
    self.paid_on     = log.map { |e| e['on'] }.compact.max
  end

  # Every bill is issued as an invoice: stamp its number and dates on create.
  def assign_invoice_defaults
    self.issued_on      ||= period || Date.current
    self.due_on         ||= issued_on + PAYMENT_TERMS_DAYS
    self.invoice_number ||= self.class.next_invoice_number(issued_on)
  end

  # INV-<year>-<4-digit sequence>, continuing from the highest number already
  # issued that year. Retries on the unique index if two invoices race.
  def self.next_invoice_number(date = Date.current)
    year   = (date || Date.current).year
    prefix = "INV-#{year}-"
    last   = where('invoice_number LIKE ?', "#{prefix}%").maximum(:invoice_number)
    seq    = last.to_s.split('-').last.to_i + 1
    format('%s%04d', prefix, seq)
  end
end
