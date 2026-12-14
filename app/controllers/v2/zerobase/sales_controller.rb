# frozen_string_literal: true

class V2::Zerobase::SalesController < ApplicationController
  # The figures are the user's branches' (BranchReadScope).
  reads_in_branches
  include SummaryPdf

  before_action :v2_sales_json_no_cache, only: %i[dashboard orders_dashboard calendar_month]

  # The page's one date range (hero picker): the strip renders from this
  # payload server-side and the charts fetch the same range as JSON. The
  # Orders view is filtered by the same range.
  def index
    @sales_payload = V2::Analytics::SalesDashboardPayload.new(request_params: params)
    @range = @sales_payload.range
    return render_sales_pdf if summary_pdf?

    render 'v2/zerobase/sales/index'
  end

  def dashboard
    render json: V2::Analytics::SalesDashboardPayload.call(request_params: params)
  end

  # Orders tab. A separate payload because orders (Order/OrderItem — the
  # commitment) and sales (PurchaseSaleDetail — the fulfilment) are different
  # numbers; the tab exists so they can be compared, and it previously showed
  # the sales figures under order labels because nothing produced this data.
  def orders_dashboard
    render json: V2::Analytics::OrdersDashboardPayload.call(request_params: params)
  end

  def calendar_month
    render json: V2::Analytics::SalesCalendarMonthPayload.call(request_params: params)
  end

  private

  # The strip, then the Sales view's tables, then the Orders view's: the page
  # carries both, for the same range (SummaryPdf).
  def render_sales_pdf
    data = @sales_payload.call
    r = data[:report]
    prev = r[:previous] || {}
    labels = pdf_bucket_labels(@range)
    # Its own payload as the page's Orders view fetches it; All time starts at
    # the first order there, so its buckets carry their own labels.
    orders_payload = V2::Analytics::OrdersDashboardPayload.new(request_params: params)
    orders = orders_payload.call
    order_labels = pdf_bucket_labels(orders_payload.range)
    o = orders[:report]
    oprev = o[:previous] || {}
    cust = data[:customers]

    render_summary_pdf(
      title: 'Sales Summary',
      period: @range.label,
      kpis: [
        { label: 'Sales (PKR)', value: pdf_amount(r[:sales]), note: pdf_vs(r[:sales], prev[:sales], @range) },
        { label: 'Units sold', value: pdf_qty(r[:units]), note: pdf_vs(r[:units], prev[:units], @range) },
        { label: 'Sale bills', value: pdf_count(r[:bills]), note: pdf_vs(r[:bills], prev[:bills], @range) },
        { label: 'Customers', value: pdf_count(r[:customers]), note: pdf_vs(r[:customers], prev[:customers], @range) },
        { label: 'Average bill', value: pdf_amount(r[:bills].zero? ? 0 : r[:sales] / r[:bills]), note: 'per sale bill' },
        { label: 'Orders (PKR)', value: pdf_amount(o[:value]), note: pdf_vs(o[:value], oprev[:value], @range) },
        { label: 'Order count', value: pdf_count(o[:count]), note: pdf_vs(o[:count], oprev[:count], @range) },
        { label: 'Open orders (PKR)', value: pdf_amount(o[:open_orders_value]), note: 'outstanding, as of today' }
      ],
      sections: [
        { title: 'Sales by period', note: "Sales billed and payments received, per #{@range.bucket} of the range.",
          columns: ['Period', 'Sales', 'Units', 'Payments received'], align: %i[left right right right],
          rows: data[:sales_overview].each_with_index.map { |row, i|
            [labels[i], pdf_amount(row[:amount]), pdf_qty(row[:qty]), pdf_amount(data[:recovery][:payments][i])]
          },
          foot: ['Total', pdf_amount(r[:sales]), pdf_qty(r[:units]), pdf_amount(data[:recovery][:payments].sum)] },
        { title: 'Top products', columns: ['Product', 'Units', 'Sale value'], align: %i[left right right],
          rows: data[:top_products][:ranked].map { |p| [p[:name], pdf_qty(p[:quantity]), pdf_amount(p[:value])] },
          empty: 'No products sold in this period.' },
        { title: 'Sales by category', columns: ['Category', 'Sale value', 'Share'], align: %i[left right right],
          rows: pdf_breakdown_rows(data[:sales_by_category]), empty: 'No products sold in this period.' },
        { title: 'Sales by subcategory', columns: ['Subcategory', 'Sale value', 'Share'], align: %i[left right right],
          rows: pdf_breakdown_rows(data[:sales_by_subcategory]), empty: 'No products sold in this period.' },
        { title: 'Customers', columns: ['Customers', 'Count'], align: %i[left right],
          rows: [['New (first purchase in this period)', pdf_count(cust[:new_customers])],
                 ['Returning', pdf_count(cust[:old_customers])],
                 ['Bills with no customer account', pdf_count(cust[:unknown_accounts])]] },
        { title: 'Orders by period', columns: ['Period', 'Order value', 'Units'], align: %i[left right right],
          rows: orders[:orders_overview].each_with_index.map { |row, i| [order_labels[i], pdf_amount(row[:amount]), pdf_qty(row[:qty])] },
          foot: ['Total', pdf_amount(o[:value]), pdf_qty(o[:units])] },
        { title: 'Orders by status', columns: ['Status', 'Order value', 'Share'], align: %i[left right right],
          rows: pdf_breakdown_rows(orders[:orders_by_status]), empty: 'No orders in this period.' }
      ]
    )
  end

  # Avoid 304 + empty body for fetch().json() and keep JSON fresh for the SPA.
  def v2_sales_json_no_cache
    response.set_header('Cache-Control', 'no-store, no-cache, must-revalidate, private, max-age=0')
    response.set_header('Pragma', 'no-cache')
  end
end