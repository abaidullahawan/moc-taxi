# frozen_string_literal: true

# View side of V2::Analytics::SummaryRange: the one date range every summary
# page is filtered by.
module SummaryRangeHelper
  # The change pill under a KPI figure: "▲ 12.5% vs last month".
  #
  # Nothing when the range has no comparison (All time). "New vs …" when the
  # previous period was zero, since a percentage change from zero is
  # undefined. invert: true for figures where a rise is bad news (spend).
  def summary_delta(current, previous, range, invert: false)
    return ''.html_safe if range.previous.nil? || previous.nil?

    vs = tag.span("vs #{range.previous_label}", class: 'ss-range-vs')
    pct = V2::Analytics::SummaryRange.change_pct(current, previous)

    if pct.nil?
      return safe_join([tag.span('—', class: 'dz-delta dz-delta--flat'), vs], ' ') if current.to_f.zero?

      return safe_join([tag.span('New', class: "dz-delta #{invert ? 'dz-delta--down' : 'dz-delta--up'}"), vs], ' ')
    end

    if pct.zero?
      tone = 'dz-delta--flat'
      icon = nil
    else
      good = pct.positive? ^ invert
      tone = good ? 'dz-delta--up' : 'dz-delta--down'
      icon = dz_icon(pct.positive? ? :arrow_up : :arrow_down, size: 12)
    end
    text = "#{pct.positive? ? '+' : ''}#{number_with_precision(pct, precision: 1, strip_insignificant_zeros: true)}%"
    safe_join([tag.span(safe_join([icon, text].compact, ' '), class: "dz-delta #{tone}"), vs], ' ')
  end

  # The hero's date-range menu for a summary page.
  def summary_range_menu(range, path)
    render 'v2/zerobase/shared/summary_range_menu', range: range, path: path
  end
end
