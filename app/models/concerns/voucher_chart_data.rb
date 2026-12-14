# frozen_string_literal: true

# Summary "stat card" chart data for voucher-header models (Sale, Purchase),
# matching the LedgerBook / ExpenseVoucher dashboard cards consumed by
# ChartBuilder + V2::Zerobase::RecordsController.
#
# Voucher headers have no running balance, so balance cards are disabled
# (supports_balance_charts? => false) and the cards shown are:
#   * Credits     -> total billed   (total_bill)
#   * Debits      -> amount paid     (amount)
#   * All Records -> credit + debit series together
#
# ChartBuilder calls these class methods and expects the exact hash shapes below.
module VoucherChartData
  extend ActiveSupport::Concern

  class_methods do
    def supports_balance_charts?
      false
    end

    # Format the grouping key per filter window.
    def voucher_chart_date_format_for(filter)
      case filter
      when "today", "yesterday" then "%Y-%m-%d-%H" # by hour
      when "this_week", "this_month" then "%Y-%m-%d" # by day
      when "this_year" then "%Y-%m"                  # by month
      when "full_cycle" then "%Y"                    # by year
      else "%Y-%m-%d-%H"
      end
    end

    def voucher_chart_current_range_for(filter)
      case filter
      when "today"      then Time.current.beginning_of_day..Time.current.end_of_day
      when "yesterday"  then 1.day.ago.beginning_of_day..1.day.ago.end_of_day
      when "this_week"  then Time.current.beginning_of_week..Time.current.end_of_week
      when "this_month" then Time.current.beginning_of_month..Time.current.end_of_month
      when "this_year"  then Time.current.beginning_of_year..Time.current.end_of_year
      when "full_cycle" then Time.at(0)..Time.current
      else Time.current.beginning_of_day..Time.current.end_of_day
      end
    end

    def voucher_chart_previous_range_for(filter)
      case filter
      when "today"      then 1.day.ago.beginning_of_day..1.day.ago.end_of_day
      when "yesterday"  then 2.days.ago.beginning_of_day..2.days.ago.end_of_day
      when "this_week"  then 1.week.ago.beginning_of_week..1.week.ago.end_of_week
      when "this_month" then 1.month.ago.beginning_of_month..1.month.ago.end_of_month
      when "this_year"  then 1.year.ago.beginning_of_year..1.year.ago.end_of_year
      when "full_cycle" then nil
      else 1.day.ago.beginning_of_day..1.day.ago.end_of_day
      end
    end

    def voucher_chart_scope(range)
      where(created_at: range)
    end

    def voucher_chart_change_percentage(current_total, previous_total)
      if previous_total.to_f.positive?
        (((current_total - previous_total) / previous_total.to_f) * 100).round(2).clamp(-100, 100)
      elsif current_total.to_f.positive?
        100.0
      else
        0.0
      end
    end

    # Series for a single money column (total_bill -> credits, amount -> debits).
    def voucher_chart_series_for(column, filter)
      format = voucher_chart_date_format_for(filter)
      range  = voucher_chart_current_range_for(filter)
      sql    = Arel.sql("COALESCE(#{column}, 0)")

      grouped = voucher_chart_scope(range)
                  .group("DATE_FORMAT(created_at, '#{format}')")
                  .sum(sql)
                  .sort.to_h

      current_total  = voucher_chart_scope(range).sum(sql)
      previous_scope = voucher_chart_previous_range_for(filter)
      previous_total = previous_scope ? voucher_chart_scope(previous_scope).sum(sql) : 0

      {
        dates: grouped.keys,
        values: grouped.values,
        current_total: current_total.to_f,
        previous_total: previous_total.to_f,
        change_percentage: voucher_chart_change_percentage(current_total, previous_total)
      }
    end

    # CREDIT card == total billed.
    def chart_credit_data_all(filter = "today")
      s = voucher_chart_series_for("total_bill", filter)
      {
        dates: s[:dates],
        credits: s[:values],
        totals: { credits: s[:values].sum },
        current_total: s[:current_total],
        previous_total: s[:previous_total],
        change_percentage: s[:change_percentage]
      }
    end

    # Extra payments not stored on the voucher header (e.g. Sale "Add Deposit"
    # ledger rows). Returned as { date_key => amount } grouped on the same
    # format. Defaults to none; models override to contribute.
    def voucher_extra_paid_grouped(_filter)
      {}
    end

    # Total of the extra payments inside the given time range. Defaults to 0.
    def voucher_extra_paid_total(_range)
      0.0
    end

    # DEBIT card == amount paid on the voucher + any extra payments (deposits).
    def chart_debit_data_all(filter = "today")
      format = voucher_chart_date_format_for(filter)
      range  = voucher_chart_current_range_for(filter)
      sql    = Arel.sql('COALESCE(amount, 0)')

      base = voucher_chart_scope(range)
               .group("DATE_FORMAT(created_at, '#{format}')")
               .sum(sql)

      extra   = voucher_extra_paid_grouped(filter)
      grouped = base.merge(extra) { |_k, a, b| a.to_f + b.to_f }.sort.to_h

      current_total  = voucher_chart_scope(range).sum(sql).to_f + voucher_extra_paid_total(range).to_f
      previous_scope = voucher_chart_previous_range_for(filter)
      previous_total = if previous_scope
                         voucher_chart_scope(previous_scope).sum(sql).to_f + voucher_extra_paid_total(previous_scope).to_f
                       else
                         0
                       end

      {
        dates: grouped.keys,
        debits: grouped.values,
        totals: { debits: grouped.values.sum },
        current_total: current_total,
        previous_total: previous_total.to_f,
        change_percentage: voucher_chart_change_percentage(current_total, previous_total)
      }
    end

    # Balance is not applicable to voucher headers, but provide a safe shape
    # in case it is ever queried.
    def chart_balance_data_all(filter = "today")
      { dates: [], balances: [], totals: { balances: 0 }, current_total: 0.0, previous_total: 0.0, change_percentage: 0.0 }
    end

    # ALL card == billed + paid series together.
    def chart_all_data_all(filter = "day")
      format  = voucher_chart_date_format_for(filter)
      range   = voucher_chart_current_range_for(filter)
      bill_sql = Arel.sql("COALESCE(total_bill, 0)")
      paid_sql = Arel.sql("COALESCE(amount, 0)")

      credits = voucher_chart_scope(range)
                  .group("DATE_FORMAT(created_at, '#{format}')")
                  .sum(bill_sql)
                  .sort.to_h
      base_debits = voucher_chart_scope(range)
                      .group("DATE_FORMAT(created_at, '#{format}')")
                      .sum(paid_sql)
      debits = base_debits.merge(voucher_extra_paid_grouped(filter)) { |_k, a, b| a.to_f + b.to_f }.sort.to_h

      {
        dates: (credits.keys | debits.keys).sort,
        credits: credits.values,
        debits: debits.values,
        balances: [],
        totals: {
          credits: credits.values.sum,
          debits: debits.values.sum,
          balances: 0
        }
      }
    end
  end
end
