# frozen_string_literal: true

# "PDF" on the summary pages: ?pdf=1 on any summary URL, with the page's own
# range params, answers with a PDF of that page's figures.
#
# Not a print of the page. The summaries are chart pages -- ApexCharts drawn
# in the browser from JSON, laid out with CSS custom properties and grid --
# and wkhtmltopdf runs no chart JS and cannot lay that CSS out. So each
# controller hands over a spec built from the SAME payload its page renders
# (KPI tiles plus tables), and v2/zerobase/shared/summary_pdf draws it in
# plain tables. `render pdf:` then goes through Sidekiq like every other PDF
# (BackgroundPdf): the browser gets the preparing page, then the file.
#
# Spec:
#   title:    'Sales Summary'
#   period:   the range label ('This month', '1 Sep – 30 Sep 2026'), or what
#             the figures cover on the pages without a range picker
#   kpis:     [{ label:, value:, note: }]       value already formatted
#   sections: [{ title:, note:, columns: [...], align: [:left, :right, ...],
#                rows: [[...]], foot: [...], empty: 'Nothing in this period.' }]
module SummaryPdf
  extend ActiveSupport::Concern

  private

  def summary_pdf?
    params[:pdf].present?
  end

  def render_summary_pdf(title:, period:, kpis: [], sections: [])
    @summary_pdf = { title: title, period: period, kpis: kpis, sections: sections }
    render pdf: "#{title} - #{period}".squish,
           template: 'v2/zerobase/shared/summary_pdf',
           layout: 'summary_pdf',
           formats: [:html],
           page_size: 'A4',
           margin: { top: 10, bottom: 14, left: 10, right: 10 },
           encoding: 'UTF-8',
           footer: { right: 'Page [page] of [topage]', font_size: 8 },
           show_as_html: params[:debug].present?
  end

  # ---- formatting: every figure in a spec is a finished string --------------

  def pdf_amount(value)
    pdf_signed(value.to_f.round)
  end

  def pdf_qty(value)
    v = value.to_f.round(2)
    pdf_signed(v == v.to_i ? v.to_i : v)
  end

  def pdf_count(value)
    ActiveSupport::NumberHelper.number_to_delimited(value.to_i)
  end

  def pdf_pct(value)
    value.nil? ? '—' : "#{ActiveSupport::NumberHelper.number_to_rounded(value, precision: 1, strip_insignificant_zeros: true)}%"
  end

  # A true minus sign, as the strips print it.
  def pdf_signed(value)
    text = ActiveSupport::NumberHelper.number_to_delimited(value.abs)
    value.negative? ? "−#{text}" : text
  end

  # "+12.5% vs last month", the strips' delta as text. nil when the range has
  # nothing to compare with (All time).
  def pdf_vs(current, previous, range)
    return nil if range.nil? || range.previous.nil? || previous.nil?

    vs = "vs #{range.previous_label}"
    pct = V2::Analytics::SummaryRange.change_pct(current, previous)
    return(current.to_f.zero? ? "— #{vs}" : "New #{vs}") if pct.nil?

    "#{'+' if pct.positive?}#{pdf_pct(pct)} #{vs}"
  end

  # The range's buckets named in full. The charts' axis labels ("Thu", "Jan")
  # repeat across a long range and say nothing on paper without the axis.
  def pdf_bucket_labels(range)
    range.buckets.map do |b|
      from = b[:from].to_date
      to = b[:to].to_date
      case range.bucket
      when :hour then "#{b[:label]}, #{from.strftime('%-d %b %Y')}"
      when :day  then from.strftime('%a %-d %b %Y')
      when :month then from.strftime('%B %Y')
      when :year then from.year.to_s
      else from == to ? from.strftime('%-d %b %Y') : "#{from.strftime('%-d %b')} – #{to.strftime('%-d %b %Y')}"
      end
    end
  end

  # A payload's ready-made change percentage (nil when there is no baseline).
  def pdf_pct_change(pct)
    return 'no baseline' if pct.nil?

    "#{'+' if pct.to_f.positive?}#{pdf_pct(pct)}"
  end

  # Ledger rollup rows ([{ label:, credit:, debit:, balance: }]) as a table.
  def pdf_ledger_section(title, rows)
    rows = Array(rows)
    { title: title, columns: %w[Period Credit Debit Balance], align: %i[left right right right],
      rows: rows.map { |r| [r[:label], pdf_amount(r[:credit]), pdf_amount(r[:debit]), pdf_amount(r[:balance])] },
      foot: ['Total', pdf_amount(rows.sum { |r| r[:credit].to_f }), pdf_amount(rows.sum { |r| r[:debit].to_f }),
             pdf_amount(rows.sum { |r| r[:balance].to_f })] }
  end

  # Share of the rows' total, for breakdown tables.
  def pdf_share(value, total)
    total.to_f.zero? ? '—' : pdf_pct(value.to_f / total * 100)
  end

  # A name/value breakdown ([{ name:, value: }]) as rows with a share column.
  def pdf_breakdown_rows(rows, format: :amount)
    total = rows.sum { |r| r[:value].to_f }
    rows.map do |r|
      [r[:name], send("pdf_#{format}", r[:value]), pdf_share(r[:value], total)]
    end
  end
end
