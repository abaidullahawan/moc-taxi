# frozen_string_literal: true

module V2
  module Analytics
    # Per-day staff ledger credit/debit and end-of-day receivable/payable for the staff summary calendar.
    class StaffCalendarMonthPayload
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

        credit_h = daily_ledger_sum(:credit, range)
        debit_h = daily_ledger_sum(:debit, range)
        daily_net_by_date = ledger_daily_net_by_staff(range)

        balances = baseline_balances(start_date)
        cal = {}

        (start_date..end_date).each do |d|
          key = d.strftime('%Y-%m-%d')
          apply_day_net_changes!(balances, daily_net_by_date[key])
          receivable, payable = receivable_payable_totals(balances)

          cal[key] = {
            credit: (credit_h[key] || 0.0).to_f,
            debit: (debit_h[key] || 0.0).to_f,
            receivable: receivable,
            payable: payable
          }
        end

        cal
      end

      def daily_ledger_sum(column, range)
        date_sql = Arel.sql('DATE(staff_ledger_books.created_at)')
        sum_sql = Arel.sql("COALESCE(SUM(staff_ledger_books.#{column}), 0)")
        StaffLedgerBook
          .where(created_at: range)
          .group(date_sql)
          .pluck(date_sql, sum_sql)
          .to_h
          .transform_keys { |d| date_key(d) }
          .transform_values(&:to_f)
      end

      def ledger_daily_net_by_staff(range)
        date_sql = Arel.sql('DATE(staff_ledger_books.created_at)')
        net_sql = Arel.sql('COALESCE(SUM(COALESCE(staff_ledger_books.credit, 0) - COALESCE(staff_ledger_books.debit, 0)), 0)')
        rows = StaffLedgerBook
          .where(created_at: range)
          .group(date_sql, :staff_id)
          .pluck(date_sql, :staff_id, net_sql)

        rows.each_with_object({}) do |(d, sid, net), memo|
          key = date_key(d)
          memo[key] ||= {}
          memo[key][sid] = net.to_f
        end
      end

      def baseline_balances(before_date)
        balances = Staff.pluck(:id).index_with { 0.0 }
        cutoff = before_date.beginning_of_day

        StaffLedgerBook
          .where('staff_ledger_books.created_at < ?', cutoff)
          .group(:staff_id)
          .sum(Arel.sql('COALESCE(staff_ledger_books.credit, 0) - COALESCE(staff_ledger_books.debit, 0)'))
          .each do |sid, net|
            balances[sid] = (balances[sid] || 0.0) + net.to_f
          end

        balances
      end

      def apply_day_net_changes!(balances, day_changes)
        return if day_changes.blank?

        day_changes.each do |sid, net|
          balances[sid] = (balances[sid] || 0.0) + net.to_f
        end
      end

      def receivable_payable_totals(balances)
        receivable = 0.0
        payable = 0.0

        balances.each_value do |b|
          b = b.to_f
          payable += b if b.positive?
          receivable += b.abs if b.negative?
        end

        [receivable, payable]
      end

      def date_key(d)
        return d.strftime('%Y-%m-%d') if d.is_a?(Date)
        return d.to_date.strftime('%Y-%m-%d') if d.respond_to?(:to_date)

        Date.parse(d.to_s).strftime('%Y-%m-%d')
      end
    end
  end
end
