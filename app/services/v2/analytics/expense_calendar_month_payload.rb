# frozen_string_literal: true

module V2
  module Analytics
    # Per-day paid, unpaid, and total expense for the expense summary calendar.
    class ExpenseCalendarMonthPayload
      def self.call(request_params:)
        new(request_params: request_params).call
      end

      def initialize(request_params:)
        raw = request_params.respond_to?(:to_unsafe_h) ? request_params.to_unsafe_h : request_params.to_h
        @p = raw.with_indifferent_access
      end

      def call
        y = @p[:calendar_year].presence&.to_i || Time.zone.now.year
        m = @p[:calendar_month].presence&.to_i || Time.zone.now.month
        unless Date.valid_date?(y, m, 1)
          y = Time.zone.now.year
          m = Time.zone.now.month
        end

        {
          meta: { calendar_year: y, calendar_month: m },
          calendar: build_calendar(y, m)
        }
      end

      private

      def build_calendar(year, month)
        start_date = Date.new(year, month, 1)
        end_date = start_date.end_of_month
        range = start_date.in_time_zone.beginning_of_day..end_date.in_time_zone.end_of_day

        by_day = daily_debit_credit(range)

        cal = {}
        (start_date..end_date).each do |d|
          key = d.strftime('%Y-%m-%d')
          paid, unpaid = by_day[key] || [0.0, 0.0]
          cal[key] = {
            paid: paid,
            unpaid: unpaid,
            total: paid + unpaid
          }
        end
        cal
      end

      # Reads the same union ledger as ExpenseDashboardPayload, so the calendar
      # agrees with the strip and charts above it.
      #
      # It used to sum ExpenseEntry.amount and .credit directly, which was
      # wrong twice over: .credit is 0 on every row (zeroed into max_credit by
      # ExpenseEntry#create_max_expense), so no day ever showed unpaid; and
      # .amount omits the postings whose entry has since been deleted. "Paid"
      # is the debit side here and "unpaid" the credit side.
      def daily_debit_credit(range)
        sql = <<~SQL
          SELECT DATE(led.at),
                 COALESCE(SUM(led.debit), 0),
                 COALESCE(SUM(led.credit), 0)
            FROM (#{V2::Analytics::ExpenseDashboardPayload::LEDGER_SQL}) led
           WHERE led.at BETWEEN ? AND ?
           GROUP BY DATE(led.at)
        SQL
        rows = ActiveRecord::Base.connection.select_rows(
          ActiveRecord::Base.sanitize_sql_array([sql, range.first, range.last])
        )
        rows.each_with_object({}) do |(d, debit, credit), h|
          h[date_key(d)] = [debit.to_f, credit.to_f]
        end
      end

      def date_key(d)
        return d.strftime('%Y-%m-%d') if d.is_a?(Date)
        return d.to_date.strftime('%Y-%m-%d') if d.respond_to?(:to_date)

        Date.parse(d.to_s).strftime('%Y-%m-%d')
      end
    end
  end
end
