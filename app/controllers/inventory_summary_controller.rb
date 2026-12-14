# frozen_string_literal: true

# Inventory Summary — the Analytics / Reports screen at /inventory_summary.
#
# Every figure is queried in InventorySummaryAnalytics; the views hold no
# hardcoded series. Both tabs read the same instance variables, so they cannot
# disagree.
#
# Note the split the concern documents: @position is current and ignores the
# period selector, @flow is period-scoped. The views label them accordingly.
class InventorySummaryController < ApplicationController
  # Its in/out flows read only the user's history (HistoryAccess); the stock
  # position is the stored stock, untouched.
  reads_within_history
  include InventorySummaryAnalytics

  def index
    @range, @previous_range, @period_label, @partial_period = inventory_summary_period

    @products   = inventory_summary_products
    @position   = inventory_summary_position(@products)
    @flow       = inventory_summary_flow(@range, @previous_range)
    @daily      = inventory_summary_daily(@range)
    @categories = inventory_summary_categories(@products)
    @reorder    = inventory_summary_reorder(@products)
    @dead       = inventory_summary_dead(@products)

    @transactions = inventory_summary_transactions(@products, page: params[:page] || 1)

    @report_view = params[:view].presence_in(%w[products category reorder dead]) || 'products'
  end
end
