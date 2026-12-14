# frozen_string_literal: true

# View-model for the v2 Sales Summary analytics screen.
#
# The page is client-rendered: SalesDashboardPayload lands as JSON and the
# partials paint from it. These helpers exist for the parts that must be right
# BEFORE the JSON arrives, and for the arithmetic the JS should not be
# duplicating — share, recovery rate, period totals, and the decision of
# whether a section has enough data to be worth drawing at all.
#
# The rule throughout: a figure that cannot be computed returns nil, never 0.
# On an accounting screen "0%" is a claim about the business and "—" is a claim
# about the data, and conflating them is how a summary starts lying.
module V2SalesAnalyticsHelper
  # A section is only worth a chart if it has more than one non-zero point.
  # A single bar labelled "Other" is a sentence, not a visualisation — see
  # sales_by_subcategory in the live payload, which is exactly that.
  def v2sa_chartworthy?(rows, minimum: 2)
    return false if rows.blank?

    rows.count { |r| (r[:value] || r['value']).to_f.positive? } >= minimum
  end

  # Rows -> [{name:, value:, share:, width:}] ranked desc.
  # share is share-of-total (what the row contributes); width is share-of-max
  # (how long to draw the bar). Using share for both squashes every bar when one
  # category dominates, which is the failure mode in the current category chart.
  def v2sa_ranked(rows)
    list = Array(rows).map do |r|
      { name: (r[:name] || r['name']).to_s, value: (r[:value] || r['value']).to_f }
    end.reject { |r| r[:value].zero? }.sort_by { |r| -r[:value] }

    total = list.sum { |r| r[:value] }
    max   = list.first&.fetch(:value) || 0

    list.map do |r|
      r.merge(
        share: total.positive? ? (r[:value] / total * 100) : 0,
        width: max.positive? ? (r[:value] / max * 100) : 0
      )
    end
  end

  # Recovery rate = payments received against sales billed.
  #
  # Deliberately nil-safe rather than zero-safe: with no sales in the period the
  # ratio is undefined, and rendering "0%" would read as "we collected nothing"
  # when the truth is "we billed nothing".
  def v2sa_recovery_rate(sales, payments)
    sales = sales.to_f
    return nil unless sales.positive?

    payments.to_f / sales * 100
  end

  # Sum of a recovery/comparison series, which arrive as bare float arrays.
  def v2sa_sum(series)
    Array(series).sum(&:to_f)
  end

  # Index of the largest point, used to name the peak bucket ("Peak 14:00").
  # nil when every point is zero, so the caller omits the line rather than
  # confidently reporting the first empty hour as the peak.
  def v2sa_peak_index(series)
    values = Array(series).map(&:to_f)
    return nil unless values.any?(&:positive?)

    values.index(values.max)
  end

  # Two series on one axis only work while they are the same order of
  # magnitude. Live data has sales ~300k against payments ~8.4M on the same
  # week, where a shared axis flattens sales into the baseline and the chart
  # stops carrying information.
  #
  # 8x is the point where the smaller series drops under ~12% of the plot
  # height and its shape becomes unreadable.
  def v2sa_needs_dual_axis?(series_a, series_b, threshold: 8)
    a = Array(series_a).map(&:to_f).max.to_f
    b = Array(series_b).map(&:to_f).max.to_f
    return false unless a.positive? && b.positive?

    [a / b, b / a].max >= threshold
  end
end
