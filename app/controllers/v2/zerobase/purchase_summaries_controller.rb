# frozen_string_literal: true

class V2::Zerobase::PurchaseSummariesController < ApplicationController
  # The figures are the user's branches' (BranchReadScope).
  reads_in_branches
  include SummaryPdf

  before_action :v2_purchase_json_no_cache, only: %i[dashboard calendar_month]

  # The page's one date range (hero picker): the strip renders from this
  # payload server-side and the charts fetch the same range as JSON.
  def index
    @purchase_payload = V2::Analytics::PurchaseDashboardPayload.new(request_params: params)
    @range = @purchase_payload.range
    return render_purchase_pdf if summary_pdf?

    render 'v2/zerobase/purchase_summaries/index'
  end

  def dashboard
    render json: V2::Analytics::PurchaseDashboardPayload.call(request_params: params)
  end

  def calendar_month
    render json: V2::Analytics::PurchaseCalendarMonthPayload.call(request_params: params)
  end

  private

  # The strip and the page's tables, for the same range (SummaryPdf).
  def render_purchase_pdf
    data = @purchase_payload.call
    cards = @purchase_payload.summary_cards
    prev = cards[:previous] || {}
    labels = pdf_bucket_labels(@range)
    value = data[:comparison][:current]
    units = data[:intake][:data]

    render_summary_pdf(
      title: 'Purchase Summary',
      period: @range.label,
      kpis: [
        { label: 'Purchases (PKR)', value: pdf_amount(cards[:amount]), note: pdf_vs(cards[:amount], prev[:amount], @range) },
        { label: 'Units received', value: pdf_qty(cards[:units]), note: pdf_vs(cards[:units], prev[:units], @range) },
        { label: 'Purchase bills', value: pdf_count(cards[:bills]), note: pdf_vs(cards[:bills], prev[:bills], @range) },
        { label: 'Suppliers', value: pdf_count(cards[:suppliers]), note: "purchased from #{@range.phrase}" },
        { label: 'Average bill', value: pdf_amount(cards[:bills].zero? ? 0 : cards[:amount] / cards[:bills]), note: 'per purchase bill' }
      ],
      sections: [
        { title: 'Purchases by period', note: "Purchase value and units received, per #{@range.bucket} of the range.",
          columns: ['Period', 'Purchases', 'Units received', 'Running total'], align: %i[left right right right],
          rows: labels.each_with_index.map { |label, i|
            [label, pdf_amount(value[i]), pdf_qty(units[i]), pdf_amount(data[:purchase_overview][:data][i])]
          },
          foot: ['Total', pdf_amount(value.sum), pdf_qty(units.sum), ''] },
        { title: 'Top products', columns: ['Product', 'Units', 'Cost'], align: %i[left right right],
          rows: data[:top_products].map { |p| [p[:name], pdf_qty(p[:quantity]), pdf_amount(p[:value])] },
          empty: 'No products purchased in this period.' },
        { title: 'Purchases by category', columns: ['Category', 'Cost', 'Share'], align: %i[left right right],
          rows: pdf_breakdown_rows(data[:purchases_by_category]), empty: 'No products purchased in this period.' },
        { title: 'Purchases by subcategory', columns: ['Subcategory', 'Cost', 'Share'], align: %i[left right right],
          rows: pdf_breakdown_rows(data[:purchases_by_subcategory]), empty: 'No products purchased in this period.' }
      ]
    )
  end

  def v2_purchase_json_no_cache
    response.set_header('Cache-Control', 'no-store, no-cache, must-revalidate, private, max-age=0')
    response.set_header('Pragma', 'no-cache')
  end
end
