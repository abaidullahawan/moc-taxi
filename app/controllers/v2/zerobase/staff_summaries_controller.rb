# frozen_string_literal: true

class V2::Zerobase::StaffSummariesController < ApplicationController
  include SummaryPdf

  before_action :v2_staff_json_no_cache, only: %i[dashboard calendar_month]

  def index
    return render_staff_pdf if summary_pdf?

    render 'v2/zerobase/staff_summaries/index'
  end

  def dashboard
    render json: V2::Analytics::StaffDashboardPayload.call
  end

  def calendar_month
    render json: V2::Analytics::StaffCalendarMonthPayload.call(request_params: params)
  end

  private

  # The page has no range picker: its figures are today, this week, this
  # month and this year, so the PDF says so section by section (SummaryPdf).
  def render_staff_pdf
    data = V2::Analytics::StaffDashboardPayload.call
    r = data[:report]
    status = data[:staff_status]
    headcount = status[:series].sum
    today = Time.zone.today

    render_summary_pdf(
      title: 'Staff Summary',
      period: "As of #{Time.zone.today.strftime('%-d %b %Y')}",
      kpis: [
        { label: 'Credit today (PKR)', value: pdf_amount(r[:today_credit]), note: "#{pdf_pct_change(r[:today_credit_vs_yesterday_pct])} vs yesterday" },
        { label: 'Debit today (PKR)', value: pdf_amount(r[:today_debit]), note: "#{pdf_pct_change(r[:today_debit_vs_yesterday_pct])} vs yesterday" },
        { label: 'Balance today', value: pdf_amount(r[:today_balance]), note: 'credit less debit' },
        { label: 'Balance this week', value: pdf_amount(r[:week_current_balance]),
          note: "previous week #{pdf_amount(r[:week_previous_balance])} (#{pdf_pct_change(r[:week_change_pct])})" },
        { label: 'Staff on record', value: pdf_count(headcount), note: 'people, not currency' }
      ],
      sections: [
        pdf_group_section('Today by department', data[:credit_by_group], data[:debit_by_group]),
        pdf_group_section('This month by department', data[:credit_by_group_month], data[:debit_by_group_month]),
        { title: 'Headcount by status', columns: %w[Status Staff Share], align: %i[left right right],
          rows: status[:labels].zip(status[:series]).map { |label, n| [label, pdf_count(n), pdf_share(n, headcount)] } },
        # Up to today: the months and days still to come are not zeros.
        pdf_ledger_section('This year by month', data[:staff_overview][:current_year_by_month].first(today.month)),
        pdf_ledger_section('This month by day', data[:staff_overview][:current_month_by_day].first(today.day))
      ]
    )
  end

  # Credit and debit per department, from the payload's two label/series pairs.
  def pdf_group_section(title, credit, debit)
    names = (Array(credit[:labels]) + Array(debit[:labels])).uniq - ['No activity today']
    c = Array(credit[:labels]).zip(Array(credit[:series])).to_h
    d = Array(debit[:labels]).zip(Array(debit[:series])).to_h
    { title: title, columns: %w[Department Credit Debit Balance], align: %i[left right right right],
      rows: names.map { |n| [n, pdf_amount(c[n]), pdf_amount(d[n]), pdf_amount(c[n].to_f - d[n].to_f)] },
      foot: ['Total', pdf_amount(c.values.sum), pdf_amount(d.values.sum), pdf_amount(c.values.sum - d.values.sum)],
      empty: 'No staff ledger activity.' }
  end

  def v2_staff_json_no_cache
    response.set_header('Cache-Control', 'no-store, no-cache, must-revalidate, private, max-age=0')
    response.set_header('Pragma', 'no-cache')
  end
end
