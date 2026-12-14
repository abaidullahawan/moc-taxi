# frozen_string_literal: true

class V2::Zerobase::ProductSummariesController < ApplicationController
  # The figures are the user's branches' (BranchReadScope).
  reads_in_branches
  include SummaryPdf

  # Reads the Sales payload (the charts fetch it as JSON from the sales
  # dashboard endpoint) for the page's one date range.
  def index
    @sales_payload = V2::Analytics::SalesDashboardPayload.new(request_params: params)
    @range = @sales_payload.range
    return render_product_pdf if summary_pdf?

    render 'v2/zerobase/product_summaries/index'
  end

  private

  # The strip and the page's tables, for the same range (SummaryPdf). Stock
  # figures are a snapshot of today, whatever the range, as on the page.
  def render_product_pdf
    data = @sales_payload.call
    r = data[:report]
    prev = r[:previous] || {}
    status = data[:stock_status]
    labels = pdf_bucket_labels(@range)
    movement = data[:movement]

    render_summary_pdf(
      title: 'Stock / Inventory Summary',
      period: @range.label,
      kpis: [
        { label: 'Stock on hand', value: pdf_qty(r[:stock_on_hand]), note: 'units, as of today' },
        { label: 'Units sold', value: pdf_qty(r[:units]), note: pdf_vs(r[:units], prev[:units], @range) },
        { label: 'Sale value (PKR)', value: pdf_amount(r[:product_sale_total]),
          note: pdf_vs(r[:product_sale_total], prev[:product_sale_total], @range) },
        { label: 'Low or out of stock', value: pdf_count(status[:low_stock] + status[:out_of_stock]),
          note: "#{status[:out_of_stock]} out, #{status[:low_stock]} low, as of today" }
      ],
      sections: [
        { title: 'Stock status', note: 'Products by stock against their minimum, as of today.',
          columns: ['Status', 'Products', 'Share'], align: %i[left right right],
          rows: pdf_breakdown_rows([{ name: 'In stock', value: status[:in_stock] },
                                    { name: 'Low stock', value: status[:low_stock] },
                                    { name: 'Out of stock', value: status[:out_of_stock] }], format: :count) },
        { title: 'Stock by category', note: 'Units held, as of today.',
          columns: ['Category', 'Units', 'Share'], align: %i[left right right],
          rows: pdf_breakdown_rows(data[:stock_by_category], format: :qty), empty: 'No products on record.' },
        { title: 'Stock by subcategory', note: 'Units held, as of today.',
          columns: ['Subcategory', 'Units', 'Share'], align: %i[left right right],
          rows: pdf_breakdown_rows(data[:stock_by_subcategory], format: :qty), empty: 'No products on record.' },
        { title: 'Movement by period', note: "Units sold and their value, per #{@range.bucket} of the range.",
          columns: ['Period', 'Units sold', 'Sale value'], align: %i[left right right],
          rows: labels.each_with_index.map { |label, i| [label, pdf_qty(movement[:units][i]), pdf_amount(movement[:value][i])] },
          foot: ['Total', pdf_qty(movement[:units].sum), pdf_amount(movement[:value].sum)] },
        { title: 'Best sellers', columns: ['Product', 'Units', 'Sale value'], align: %i[left right right],
          rows: data[:top_products][:ranked].map { |p| [p[:name], pdf_qty(p[:quantity]), pdf_amount(p[:value])] },
          empty: 'No products sold in this period.' }
      ]
    )
  end
end
