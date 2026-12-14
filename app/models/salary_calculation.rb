# frozen_string_literal: true

# Mobile Shop only — used exclusively by SalaryCalculationsController / views.
# Worksheet storage for lunch, OT, and optional payable-salary override per month.
# Does not create or update Salaries, SalaryDetails, payments, or ledger entries.
#
# Balance is derived, not stored: payable_salary + lunch + overtime − advance.
class SalaryCalculation < ApplicationRecord
  belongs_to :staff

  validates :month_on, presence: true
  validates :staff_id, uniqueness: { scope: :month_on, message: 'already has a row for this month' }
  validates :lunch_payment, :overtime,
            numericality: { greater_than_or_equal_to: 0, allow_nil: false }
  validates :payable_salary,
            numericality: { greater_than_or_equal_to: 0 },
            allow_nil: true

  before_validation :normalize_month_on

  scope :for_month, ->(date) { where(month_on: date.to_date.beginning_of_month) }

  def self.month_on_for(date)
    date.to_date.beginning_of_month
  end

  def monthly_salary
    staff&.staff_salary_or_wage.to_f
  end
  alias total_salary monthly_salary

  def advance_amount
    staff&.advance_amount.to_f
  end

  # Present-day salary: (monthly ÷ days in month) × attendance days.
  def self.earned_salary_for(monthly:, month_on:, days:)
    month_days = month_on.to_date.end_of_month.day
    return 0.0 unless month_days.positive?

    (monthly.to_f / month_days) * days.to_i
  end

  def earned_salary_for(days:)
    self.class.earned_salary_for(monthly: monthly_salary, month_on: month_on, days: days)
  end

  # Saved override, or attendance-based default when payable_salary is nil.
  def payable_amount(days:)
    return payable_salary.to_f unless payable_salary.nil?

    earned_salary_for(days: days)
  end

  def balance_for(days:)
    payable_amount(days: days) + lunch_payment.to_f + overtime.to_f - advance_amount
  end

  def balance
    balance_for(days: 0)
  end

  private

  def normalize_month_on
    self.month_on = month_on.to_date.beginning_of_month if month_on.present?
  end
end
