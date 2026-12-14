# frozen_string_literal: true

# Expense Summary — the Analytics / Reports screen at /expense_summaries.
#
# Every figure is queried in ExpenseSummaryAnalytics; the views hold no
# hardcoded series. Both tabs read the same instance variables, so they cannot
# disagree.
class ExpenseSummariesController < ApplicationController
  # The figures are the user's branches' (BranchReadScope).
  reads_in_branches
  include ExpenseSummaryAnalytics

  def index
    @range, @previous_range, @period_label, @partial_period = expense_summary_period

    @headline     = expense_summary_headline(@range, @previous_range)
    @daily        = expense_summary_daily(@range)
    @daily_prev   = expense_summary_daily(@previous_range)
    @categories   = expense_summary_categories(@range, @previous_range)
    @largest      = expense_summary_largest(@range)
    @weekdays     = expense_summary_weekdays(@range)
    @transactions = expense_summary_transactions(@range, page: params[:page] || 1)

    @report_view = params[:view].presence_in(%w[entries category day largest]) || 'entries'
  end
end
