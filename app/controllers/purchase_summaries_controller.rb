# frozen_string_literal: true

# Purchase Summary — the Analytics / Reports screen at /purchase_summaries.
#
# Every figure is queried in PurchaseSummaryAnalytics; the views hold no
# hardcoded series. Both tabs read the same instance variables, so they cannot
# disagree.
class PurchaseSummariesController < ApplicationController
  # The figures are the user's branches' (BranchReadScope).
  reads_in_branches
  include PurchaseSummaryAnalytics

  def index
    @range, @previous_range, @period_label, @partial_period = purchase_summary_period

    @headline     = purchase_summary_headline(@range, @previous_range)
    @daily        = purchase_summary_daily(@range)
    @daily_prev   = purchase_summary_daily(@previous_range)
    @suppliers    = purchase_summary_suppliers(@range)
    @categories   = purchase_summary_categories(@range)
    @products     = purchase_summary_products(@range, @previous_range)
    @activity     = purchase_summary_activity(@range)
    @transactions = purchase_summary_transactions(@range, page: params[:page] || 1)

    @report_view = params[:view].presence_in(
      %w[transactions day supplier product category]
    ) || 'transactions'
  end
end
