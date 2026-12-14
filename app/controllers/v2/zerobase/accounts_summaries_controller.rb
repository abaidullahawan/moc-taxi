# frozen_string_literal: true

class V2::Zerobase::AccountsSummariesController < ApplicationController
  include SummaryPdf

  before_action :set_accounts_pos_setting
  before_action :v2_accounts_json_no_cache, only: %i[dashboard calendar_month]

  # The page's one date range (hero picker): the strip renders from this
  # payload server-side and the charts fetch the same range as JSON.
  def index
    @accounts_payload = V2::Analytics::AccountsDashboardPayload.new(request_params: params, pos_setting: @pos_setting)
    @range = @accounts_payload.range
    return render_accounts_pdf if summary_pdf?

    render 'v2/zerobase/accounts_summaries/index'
  end

  def dashboard
    render json: V2::Analytics::AccountsDashboardPayload.call(request_params: params, pos_setting: @pos_setting)
  end

  def calendar_month
    render json: V2::Analytics::AccountsCalendarMonthPayload.call(request_params: params)
  end

  private

  # The strip and the page's tables, for the same range (SummaryPdf).
  # Balance is credit − debit, as on the page.
  def render_accounts_pdf
    data = @accounts_payload.call
    r = data[:report]
    labels = pdf_bucket_labels(@range)
    credit = data[:recovery][:credit]
    debit = data[:recovery][:debit]
    running = 0.0

    render_summary_pdf(
      title: 'Accounts Summary',
      period: @range.label,
      kpis: [
        { label: 'Net balance (PKR)', value: pdf_amount(r[:balance]), note: pdf_vs(r[:balance], r[:previous_balance], @range) },
        { label: 'Credit in', value: pdf_amount(r[:credit]), note: pdf_vs(r[:credit], r[:previous_credit], @range) },
        { label: 'Debit out', value: pdf_amount(r[:debit]), note: pdf_vs(r[:debit], r[:previous_debit], @range) },
        { label: 'Active accounts', value: pdf_count(r[:active_accounts]), note: "with a posting #{@range.phrase}" }
      ],
      sections: [
        { title: 'Money movement by period', note: "Per #{@range.bucket} of the range; the balance runs across it.",
          columns: ['Period', 'Credit', 'Debit', 'Net', 'Running balance'], align: %i[left right right right right],
          rows: labels.each_with_index.map { |label, i|
            net = credit[i].to_f - debit[i].to_f
            running += net
            [label, pdf_amount(credit[i]), pdf_amount(debit[i]), pdf_amount(net), pdf_amount(running)]
          },
          foot: ['Total', pdf_amount(r[:credit]), pdf_amount(r[:debit]), pdf_amount(r[:balance]), ''] },
        { title: 'Top credit accounts', columns: ['Account', 'Credit', 'Share'], align: %i[left right right],
          rows: pdf_breakdown_rows(data[:top_credit_accounts]), empty: 'No credit postings in this period.' },
        { title: 'Top debit accounts', columns: ['Account', 'Debit', 'Share'], align: %i[left right right],
          rows: pdf_breakdown_rows(data[:top_debit_accounts]), empty: 'No debit postings in this period.' }
      ]
    )
  end

  def set_accounts_pos_setting
    @pos_setting = PosSetting.last
    return unless @pos_setting.present?

    @pos_setting_sys_type = @pos_setting.sys_type
    @pos_setting_sys_type_downcase = @pos_setting.sys_type&.downcase
  end

  def v2_accounts_json_no_cache
    response.set_header('Cache-Control', 'no-store, no-cache, must-revalidate, private, max-age=0')
    response.set_header('Pragma', 'no-cache')
  end
end
