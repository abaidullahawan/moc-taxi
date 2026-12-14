# frozen_string_literal: true

module V2
  module Analytics
    # Per-day credit, debit, and net balance for the accounts summary calendar.
    class AccountsCalendarMonthPayload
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
        range = start_date.beginning_of_day..end_date.end_of_day

        credit_h = daily_sum_by_date(:credit, range)
        debit_h = daily_sum_by_date(:debit, range)

        cal = {}
        (start_date..end_date).each do |d|
          key = d.strftime('%Y-%m-%d')
          credit = (credit_h[key] || 0.0).to_f
          debit = (debit_h[key] || 0.0).to_f
          cal[key] = {
            credit: credit,
            debit: debit,
            balance: credit - debit
          }
        end
        cal
      end

      def daily_sum_by_date(column, range)
        date_sql = Arel.sql('DATE(payments.created_at)')
        sum_sql = Arel.sql("COALESCE(SUM(payments.#{column}), 0)")
        Payment
          .where(created_at: range)
          .group(date_sql)
          .pluck(date_sql, sum_sql)
          .to_h
          .transform_keys { |d| date_key(d) }
          .transform_values(&:to_f)
      end

      def date_key(d)
        return d.strftime('%Y-%m-%d') if d.is_a?(Date)
        return d.to_date.strftime('%Y-%m-%d') if d.respond_to?(:to_date)

        Date.parse(d.to_s).strftime('%Y-%m-%d')
      end
    end
  end
end
