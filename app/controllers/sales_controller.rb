# frozen_string_literal: true

# Sales Summary — the Analytics / Reports screen at /sales.
#
# Every figure the screen draws is queried in SalesSummaryAnalytics; the views
# hold no hardcoded series. Changing the period (or the category / customer
# filter) re-runs the same action, so both tabs always describe the same window.
class SalesController < ApplicationController
  # The figures are the user's branches' (BranchReadScope).
  reads_in_branches
  include SalesSummaryAnalytics

  def index
    @range, @previous_range, @period_label, @partial_period = sales_summary_period

    @headline    = sales_summary_headline(@range, @previous_range)
    @daily       = sales_summary_daily(@range)
    @daily_prev  = sales_summary_daily(@previous_range)
    @categories  = sales_summary_categories(@range, @previous_range)
    @products    = sales_summary_products(@range, @previous_range)
    @customers   = sales_summary_customers(@range)
    @activity    = sales_summary_activity(@range)
    @weekdays    = sales_summary_weekdays(@range)
    @transactions = sales_summary_transactions(@range, page: params[:page] || 1)

    @report_view = params[:view].presence_in(
      %w[transactions day product customer category]
    ) || 'transactions'
  end
end
