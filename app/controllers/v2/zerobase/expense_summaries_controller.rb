# frozen_string_literal: true

class V2::Zerobase::ExpenseSummariesController < ApplicationController
  include SummaryPdf

  before_action :v2_expense_json_no_cache, only: %i[dashboard calendar_month]

  def index
    per_page = params[:per].presence&.to_i || 10
    per_page = 10 unless [10, 20, 50, 100].include?(per_page)

    # The page's one date range (hero picker). The strip renders from this
    # payload server-side; the charts fetch the same range as JSON; and the
    # Reports table lists the entries inside it.
    @expense_payload = V2::Analytics::ExpenseDashboardPayload.new(request_params: params)
    @range = @expense_payload.range
    return render_expense_pdf if summary_pdf?

    @expense_entries = ExpenseEntry
      .includes(:expense_type, :account)
      .where('expense_entries.amount > 0 OR expense_entries.credit > 0')
      .where(created_at: @range.time_range)
      .order(created_at: :desc)
      .page(params[:page])
      .per(per_page)

    render 'v2/zerobase/expense_summaries/index'
  end

  # Server-side filter: ?range= (or range=custom&from=&to=) picks the one
  # window every panel reports for. SummaryRange whitelists it, so an unknown
  # value falls back to the default rather than reaching a query.
  def dashboard
    render json: V2::Analytics::ExpenseDashboardPayload.call(request_params: params)
  end

  def calendar_month
    render json: V2::Analytics::ExpenseCalendarMonthPayload.call(request_params: params)
  end

  private

  # The strip and the page's tables, for the same range (SummaryPdf). Read
  # from the same union ledger as the page, so the figures match it.
  def render_expense_pdf
    data = @expense_payload.call
    cd = data[:credit_debit][:cards]
    committed = data[:committed]
    labels = pdf_bucket_labels(@range)
    series = data[:credit_debit][:series]
    by_type = data[:credit_debit][:by_type]

    kpis = [
      { label: 'Debit (PKR)', value: pdf_amount(cd[:debit]), note: pdf_vs(cd[:debit], cd[:previous_debit], @range) },
      { label: 'Credit (PKR)', value: pdf_amount(cd[:credit]), note: pdf_vs(cd[:credit], cd[:previous_credit], @range) },
      { label: 'Total spend', value: pdf_amount(cd[:total]),
        note: pdf_vs(cd[:total], cd[:previous_total], @range) || "debit and credit, #{@range.phrase}" },
      { label: 'Daily average', value: pdf_amount(cd[:daily_average]), note: "over #{@range.days} #{'day'.pluralize(@range.days)}" }
    ]
    unless committed[:unbilled_count].to_i.zero?
      kpis << { label: 'Committed', value: pdf_amount(committed[:unbilled_credit]),
                note: "#{committed[:unbilled_count]} #{'voucher'.pluralize(committed[:unbilled_count])} not yet billed, as of today" }
    end

    render_summary_pdf(
      title: 'Expense Summary',
      period: @range.label,
      kpis: kpis,
      sections: [
        { title: 'Credit & debit by period', note: "Per #{@range.bucket} of the range.",
          columns: %w[Period Debit Credit Total], align: %i[left right right right],
          rows: labels.each_with_index.map { |label, i|
            dr = series[i][:debit]
            cr = series[i][:credit]
            [label, pdf_amount(dr), pdf_amount(cr), pdf_amount(dr + cr)]
          },
          foot: ['Total', pdf_amount(cd[:debit]), pdf_amount(cd[:credit]), pdf_amount(cd[:total])] },
        { title: 'Spend by expense type', columns: ['Expense type', 'Debit', 'Credit', 'Total', 'Share'],
          align: %i[left right right right right],
          rows: by_type.sort_by { |t| -(t[:debit] + t[:credit]) }.map { |t|
            total = t[:debit] + t[:credit]
            [t[:name], pdf_amount(t[:debit]), pdf_amount(t[:credit]), pdf_amount(total), pdf_share(total, cd[:total])]
          },
          empty: 'No expenses in this period.' }
      ]
    )
  end

  def v2_expense_json_no_cache
    response.set_header('Cache-Control', 'no-store, no-cache, must-revalidate, private, max-age=0')
    response.set_header('Pragma', 'no-cache')
  end
end
