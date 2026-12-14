# frozen_string_literal: true

# The voucher side of the Expense summary.
#
# ExpenseSummariesController summarises the BILL side — ExpenseEntry rows, which
# are what an Expense (the bill) is made of. Vouchers are a separate ledger:
# ExpenseVoucher headers with ExpenseEntryVoucher lines carrying credit and
# debit. Nothing summarised those, so the sidebar's single "Summary" answered
# only half the question and there was no screen at all that said what the
# voucher ledger held.
#
# This is deliberately a much smaller screen than the bill dashboard: totals,
# the split by expense type, a recent-vouchers list and a month trend. The bill
# dashboard's paid/unpaid and account panels have no counterpart here — a
# voucher entry is a credit or a debit, not paid or unpaid.
class V2::Zerobase::ExpenseVoucherSummariesController < ApplicationController
  include SummaryPdf

  def index
    # The page's one date range (hero picker); every figure below is for it.
    @range = V2::Analytics::SummaryRange.from_params(
      params, earliest: -> { ExpenseEntryVoucher.minimum(:created_at) }
    )
    window = @range.time_range

    vouchers = ExpenseVoucher.where(created_at: window)
    entries  = typed_entries.where(created_at: window)

    @voucher_count = vouchers.count
    @entry_count   = entries.count

    # COALESCE rather than plain sum: both columns are nullable, and a NULL in
    # either turned the whole figure into nil for the view to print as blank.
    @total_credit, @total_debit = credit_debit(entries)
    @net_balance = @total_credit - @total_debit

    # The same two sides for the comparison window, for the cards' deltas.
    if (prev = @range.previous)
      @prev_credit, @prev_debit = credit_debit(typed_entries.where(created_at: prev.time_range))
    end

    @avg_per_voucher = @voucher_count.positive? ? (@total_credit + @total_debit) / @voucher_count : 0.0

    @by_type = entries.joins(:expense_type)
                      .group('expense_types.title')
                      .pluck(
                        Arel.sql('expense_types.title'),
                        Arel.sql('COALESCE(SUM(expense_entry_vouchers.credit), 0)'),
                        Arel.sql('COALESCE(SUM(expense_entry_vouchers.debit), 0)'),
                        Arel.sql('COUNT(expense_entry_vouchers.id)')
                      )
                      .map { |title, credit, debit, count|
                        { title: title, credit: credit.to_f, debit: debit.to_f, count: count.to_i }
                      }
                      .sort_by { |row| -(row[:credit] + row[:debit]) }

    # The bar each type's row is drawn against — the largest turnover in the
    # set, so the widest bar is always full and the rest read against it.
    @by_type_peak = @by_type.map { |row| row[:credit] + row[:debit] }.max.to_f

    @recent_vouchers = ExpenseVoucher.includes(:expense_type)
                                     .where(created_at: window)
                                     .order(created_at: :desc)
                                     .limit(8)

    @monthly = trend_series
    render_expense_voucher_pdf if summary_pdf?
  end

  private

  # The page's figures, for the same range (SummaryPdf).
  def render_expense_voucher_pdf
    render_summary_pdf(
      title: 'Expense Voucher Summary',
      period: @range.label,
      kpis: [
        { label: 'Credit (PKR)', value: pdf_amount(@total_credit), note: pdf_vs(@total_credit, @prev_credit, @range) },
        { label: 'Debit (PKR)', value: pdf_amount(@total_debit), note: pdf_vs(@total_debit, @prev_debit, @range) },
        { label: 'Net balance', value: pdf_amount(@net_balance), note: 'credit less debit' },
        { label: 'Vouchers', value: pdf_count(@voucher_count), note: "#{pdf_count(@entry_count)} #{'line'.pluralize(@entry_count)}" },
        { label: 'Average per voucher', value: pdf_amount(@avg_per_voucher), note: 'credit and debit' }
      ],
      sections: [
        { title: 'By expense type', columns: ['Expense type', 'Lines', 'Credit', 'Debit', 'Share'],
          align: %i[left right right right right],
          rows: @by_type.map { |t|
            [t[:title], pdf_count(t[:count]), pdf_amount(t[:credit]), pdf_amount(t[:debit]),
             pdf_share(t[:credit] + t[:debit], @total_credit + @total_debit)]
          },
          foot: ['Total', pdf_count(@by_type.sum { |t| t[:count] }), pdf_amount(@total_credit), pdf_amount(@total_debit), ''],
          empty: 'No voucher lines in this period.' },
        { title: 'Turnover by period', columns: %w[Period Lines Credit Debit], align: %i[left right right right],
          rows: @monthly.map { |m| [m[:full], pdf_count(m[:count]), pdf_amount(m[:credit]), pdf_amount(m[:debit])] } },
        { title: 'Recent vouchers', note: 'The latest vouchers in the range.',
          columns: ['Voucher', 'Expense type', 'Narration', 'Amount', 'Date'], align: %i[left left left right left],
          rows: @recent_vouchers.map { |v|
            [v.code.presence || "Voucher ##{v.id}", v.expense_type&.title || '—', v.comment.presence || '—',
             pdf_amount(v.amount), v.created_at&.strftime('%-d %b %Y') || '—']
          },
          empty: 'No vouchers in this period.' }
      ]
    )
  end

  def typed_entries
    ExpenseEntryVoucher.where.not(expense_type_id: nil)
  end

  def credit_debit(scope)
    [scope.sum(Arel.sql('COALESCE(credit, 0)')).to_f, scope.sum(Arel.sql('COALESCE(debit, 0)')).to_f]
  end

  # Voucher turnover across the range, one column per bucket of it (days for
  # a month, months for a year, …). Kept as @monthly with the same row shape
  # the view's column chart already draws.
  def trend_series
    scope   = ExpenseEntryVoucher.all
    column  = 'expense_entry_vouchers.created_at'
    credits = @range.series(scope, column, 'COALESCE(SUM(expense_entry_vouchers.credit), 0)')
    debits  = @range.series(scope, column, 'COALESCE(SUM(expense_entry_vouchers.debit), 0)')
    counts  = @range.series(scope, column, 'COUNT(expense_entry_vouchers.id)')

    @range.buckets.each_with_index.map do |b, i|
      {
        label:  b[:label],
        # The hover card names the whole bucket, since a short axis label
        # ("Mon", "Jan") can repeat.
        full:   bucket_title(b),
        credit: credits[i],
        debit:  debits[i],
        count:  counts[i].to_i
      }
    end
  end

  def bucket_title(b)
    from = b[:from].to_date
    to   = b[:to].to_date
    case @range.bucket
    when :hour then "#{b[:label]}, #{from.strftime('%-d %b %Y')}"
    when :day  then from.strftime('%A %-d %B %Y')
    when :year then from.year.to_s
    else from == to ? from.strftime('%-d %b %Y') : "#{from.strftime('%-d %b')} – #{to.strftime('%-d %b %Y')}"
    end
  end
end
