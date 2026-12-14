# frozen_string_literal: true

# Formatting for the Sales Summary screen.
#
# The rule the screen follows: tables and figure strips carry precise values,
# chart axes carry compact ones, and the two are never mixed inside a single
# panel. Everything a user might compare down a column is tabular-lined by the
# .ss-nums class in the stylesheet.
module SalesSummaryHelper
  # Money without decimals. Rupee amounts in this app run to seven figures and
  # the paisa is never meaningful at summary grain, so showing it only adds
  # digits to scan past.
  def sales_money(value)
    number_with_delimiter(value.to_f.round, delimiter: ',')
  end

  def sales_number(value)
    number_with_delimiter(value.to_f.round, delimiter: ',')
  end

  # Compact form for chart axes only: 1.2M / 340k / 820.
  def sales_compact(value)
    amount = value.to_f.abs

    if amount >= 1_000_000
      "#{number_with_precision(value.to_f / 1_000_000, precision: 1, strip_insignificant_zeros: true)}M"
    elsif amount >= 1_000
      "#{(value.to_f / 1_000).round}k"
    else
      value.to_f.round.to_s
    end
  end

  # nil means "no previous value to compare against" — a new product, or the
  # first period on record. That is different from 0% and must not render as it.
  def sales_growth(previous, current)
    return nil if previous.to_f.zero?

    ((current.to_f - previous.to_f) / previous.to_f) * 100
  end

  # A coloured caret and figure — never a filled badge. Colour is not the only
  # signal: the caret direction and the sign carry it too.
  def sales_delta_tag(growth, precision: 1)
    return tag.span('—', class: 'ss-delta ss-delta--flat') if growth.nil?

    up = growth >= 0

    tag.span(class: "ss-delta ss-delta--#{up ? 'up' : 'down'}") do
      concat(sales_caret(up))
      concat("#{up ? '+' : '−'}#{number_with_precision(growth.abs, precision: precision)}%")
    end
  end

  # A solid triangle, not a stroked chevron: at 9px a 2–3px stroke renders as a
  # thin grey tick that reads as punctuation rather than direction.
  #
  # Built with raw SVG rather than tag.svg because Rails' tag builder downcases
  # attribute names, and `viewBox` downcased to `viewbox` is ignored by SVG —
  # the icon then draws at its raw path scale, far outside the 9px box.
  def sales_caret(up)
    # Points span the full 10×10 viewBox, so the triangle fills the 9px box it
    # is drawn into rather than sitting as a dot in the middle of it.
    points = up ? '5,1 10,9 0,9' : '5,9 10,1 0,1'

    raw(<<~SVG.squish)
      <svg class="ss-caret" width="9" height="9" viewBox="0 0 10 10"
           fill="currentColor" aria-hidden="true" focusable="false">
        <polygon points="#{points}"></polygon>
      </svg>
    SVG
  end

  # Multiplier rather than a percentage when the previous period is tiny.
  # "+3500%" is arithmetically right and communicates nothing; "×36" reads.
  def sales_change_tag(previous, current)
    return tag.span('new', class: 'ss-delta ss-delta--flat') if previous.to_f.zero?

    ratio = current.to_f / previous.to_f

    if ratio >= 10
      tag.span("×#{number_with_precision(ratio, precision: 0)}", class: 'ss-delta ss-delta--up')
    else
      sales_delta_tag(sales_growth(previous, current))
    end
  end

  # Delta styled for a KPI tile, where it sits under the count rather than in a
  # meta line. Returns nil when there is nothing to compare, so the caller can
  # omit the element entirely instead of rendering an em dash.
  def sales_tile_delta(previous, current)
    return nil if previous.to_f.zero?

    ratio = current.to_f / previous.to_f
    up = current.to_f >= previous.to_f

    # A tile is narrow. "+483.8%" is both wider than the space and less legible
    # than "×5.8", so anything past a doubling switches to a multiplier.
    label =
      if ratio >= 2
        "×#{number_with_precision(ratio, precision: ratio >= 10 ? 0 : 1)}"
      else
        growth = sales_growth(previous, current)
        "#{up ? '+' : '−'}#{number_with_precision(growth.abs, precision: 1)}%"
      end

    tag.span(class: "crm-tile-delta crm-tile-delta--#{up ? 'up' : 'down'}") do
      concat(sales_caret(up))
      concat(label)
    end
  end

  # Heatmap intensity. sqrt-ish easing keeps the quiet hours visible instead of
  # collapsing everything but the peak to white.
  def sales_heat_opacity(value, max)
    return 0.06 if max.to_f.zero?

    0.06 + ((value.to_f / max.to_f)**0.6) * 0.94
  end

  def sales_period_options
    [
      ['This month', 'month'],
      ['Today', 'today'],
      ['This week', 'week'],
      ['This quarter', 'quarter'],
      ['This year', 'year']
    ]
  end
end
