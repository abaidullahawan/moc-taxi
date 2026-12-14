# frozen_string_literal: true

class V2::Zerobase::UserSummariesController < ApplicationController
  include SummaryPdf

  before_action :v2_users_json_no_cache, only: %i[dashboard calendar_month]

  def index
    return render_users_pdf if summary_pdf?

    render 'v2/zerobase/user_summaries/index'
  end

  # The period filters on this screen are served from here: the client sends
  # `overview_grain` and gets back only that period, rather than receiving all
  # three and switching between them in the browser.
  def dashboard
    render json: V2::Analytics::UsersDashboardPayload.call(request_params: params)
  end

  def calendar_month
    render json: V2::Analytics::UsersCalendarMonthPayload.call(request_params: params)
  end

  private

  # The page has no range picker: its figures are today, this week, this
  # month and this year, so the PDF says so section by section (SummaryPdf).
  def render_users_pdf
    payload = V2::Analytics::UsersDashboardPayload.new(request_params: params)
    data = payload.call
    r = data[:report]
    status = data[:user_status]
    credit = data[:credit_by_group]
    debit = data[:debit_by_group]
    unrecorded = status[:total].to_i - status[:series].sum

    render_summary_pdf(
      title: 'User Summary',
      period: "As of #{Time.zone.today.strftime('%-d %b %Y')}",
      kpis: [
        { label: 'Credit today (PKR)', value: pdf_amount(r[:today_credit]), note: "#{pdf_pct_change(r[:today_credit_vs_yesterday_pct])} vs yesterday" },
        { label: 'Debit today (PKR)', value: pdf_amount(r[:today_debit]), note: "#{pdf_pct_change(r[:today_debit_vs_yesterday_pct])} vs yesterday" },
        { label: 'Balance today', value: pdf_amount(r[:today_balance]), note: 'credit less debit' },
        { label: 'Balance this week', value: pdf_amount(r[:week_current_balance]),
          note: "previous week #{pdf_amount(r[:week_previous_balance])} (#{pdf_pct_change(r[:week_change_pct])})" },
        { label: 'Users on record', value: pdf_count(status[:total]), note: 'people, not currency' }
      ],
      sections: [
        { title: 'Today by user group', columns: ['User group', 'Credit', 'Debit', 'Balance'], align: %i[left right right right],
          rows: credit[:labels].each_with_index.filter_map { |label, i|
            c = credit[:series][i].to_f
            d = debit[:series][i].to_f
            [label, pdf_amount(c), pdf_amount(d), pdf_amount(c - d)] unless c.zero? && d.zero?
          },
          foot: ['Total', pdf_amount(credit[:series].sum), pdf_amount(debit[:series].sum),
                 pdf_amount(credit[:series].sum - debit[:series].sum)],
          empty: 'No ledger activity today.' },
        { title: 'Users by status', columns: %w[Status Users Share], align: %i[left right right],
          rows: status[:labels].zip(status[:series]).map { |label, n| [label, pdf_count(n), pdf_share(n, status[:total])] } +
                (unrecorded.positive? ? [['Not recorded', pdf_count(unrecorded), pdf_share(unrecorded, status[:total])]] : []) },
        # Up to today: the months still to come are not zeros.
        pdf_ledger_section('This year by month', payload.send(:overview_current_year_by_month).first(Time.zone.today.month)),
        pdf_ledger_section('This month by day', payload.send(:overview_current_month_by_day))
      ]
    )
  end

  def v2_users_json_no_cache
    response.set_header('Cache-Control', 'no-store, no-cache, must-revalidate, private, max-age=0')
    response.set_header('Pragma', 'no-cache')
  end
end
