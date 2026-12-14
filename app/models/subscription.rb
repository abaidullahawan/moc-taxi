# frozen_string_literal: true

# A platform Subscription for one tenant company (keyed by company_type).
#
# Like User/UserPermission, this lives in the CENTRAL database — it pins its own
# connection so it stays readable even after a request has switched the default
# ApplicationRecord connection to a per-company database. Managed only by the
# System Operator; enforced by ApplicationController#check_subscription.
class Subscription < ApplicationRecord
  establish_connection "#{Rails.env}".to_sym

  # Whether the tenant's subscription is switched on. An inactive (or lapsed)
  # subscription blocks that company's users from logging in.
  enum status: { active: 0, inactive: 1 }

  # Monthly billing ledger (paid / due per month) — separate from access.
  has_many :subscription_payments, dependent: :destroy

  validates :company_type, presence: true, uniqueness: true

  # True only when the subscription is switched on AND still within its validity
  # window. A nil expires_on means "no end date" (always valid while active).
  def active_now?
    active? && (expires_on.nil? || expires_on >= Date.current)
  end

  def expired?
    expires_on.present? && expires_on < Date.current
  end

  # Extend the monthly validity by one month and (re)activate. Counts from the
  # later of today or the current end date, so renewing early doesn't lose days.
  def renew_one_month!
    base = (expires_on && expires_on > Date.current) ? expires_on : Date.current
    update!(status: :active, started_on: started_on || Date.current, expires_on: base.next_month)
  end

  # Total balance still owed across all months (sum of each bill's unpaid part).
  def outstanding_total
    subscription_payments.outstanding.sum('amount - amount_paid')
  end

  # How many months still carry a balance (due or partially paid).
  def dues_count
    subscription_payments.outstanding.count
  end

  # Create a bill for the month access now extends through (idempotent per month).
  # Called after renewing: extending access on credit creates an unpaid invoice.
  def record_due_for_current_period!
    return unless expires_on
    subscription_payments.find_or_create_by(period: expires_on.beginning_of_month) do |p|
      p.amount = amount || 0
    end
  end

  # --- invoicing rollups ------------------------------------------------------
  def invoices
    subscription_payments
  end

  def unpaid_invoices
    subscription_payments.to_a.reject(&:paid?)
  end

  def overdue_invoices
    subscription_payments.to_a.select(&:overdue?)
  end

  def total_billed
    subscription_payments.sum(:amount)
  end

  def total_collected
    subscription_payments.sum(:amount_paid)
  end
end
