# frozen_string_literal: true

module V2
  module Analytics
    # JSON for the v2 accounts summary.
    #
    # Every panel reports for ONE date range — the page's hero picker, a
    # SummaryRange built from ?range= (or from/to). The strip, Money Movement,
    # Momentum, Account Balance and Cash Flow all cover the same window, and
    # the strip compares it with the period just before it. There are no
    # per-panel period tabs.
    #
    # Source is the Payment ledger (every payment, not one module's), as before.
    class AccountsDashboardPayload
      TOP_ACCOUNTS_LIMIT = 5

      def self.call(request_params: {}, pos_setting: nil)
        new(request_params: request_params, pos_setting: pos_setting).call
      end

      def initialize(request_params: {}, pos_setting: nil)
        @pos_setting = pos_setting || PosSetting.last
        @params = request_params
      end

      def range
        @range ||= SummaryRange.from_params(@params, earliest: -> { Payment.minimum(:created_at) })
      end

      def call
        credit = range.series(payments, 'payments.created_at', 'COALESCE(SUM(payments.credit), 0)')
        debit  = range.series(payments, 'payments.created_at', 'COALESCE(SUM(payments.debit), 0)')
        {
          range: range.to_h,
          report: report_kpis,
          # Money Movement: credit against debit per bucket of the range.
          recovery: { categories: range.labels, credit: credit, debit: debit },
          # Cash Flow: the same two sides as running totals across the range,
          # so the panel shows how the gap built up rather than repeating
          # Movement's per-bucket bars.
          credit_analytics: { labels: range.labels, values: running(credit) },
          debit_analytics: { labels: range.labels, values: running(debit) },
          top_credit_accounts: top_by_account_rows(:credit),
          top_debit_accounts: top_by_account_rows(:debit)
        }
      end

      # Public: the strip renders these server-side.
      def report_kpis
        @report_kpis ||= begin
          cur = sides_for(range.time_range)
          prev = range.previous && sides_for(range.previous.time_range)
          {
            credit: cur[:credit],
            debit: cur[:debit],
            balance: cur[:credit] - cur[:debit],
            previous_credit: prev && prev[:credit],
            previous_debit: prev && prev[:debit],
            previous_balance: prev && (prev[:credit] - prev[:debit]),
            active_accounts: payments.where(created_at: range.time_range).distinct.count(:account_id)
          }
        end
      end

      private

      def payments
        @payments ||= Payment.excluding_bill_accounts
      end

      def sides_for(window)
        credit, debit = payments.where(created_at: window)
                                .pick(Arel.sql('COALESCE(SUM(payments.credit), 0)'),
                                      Arel.sql('COALESCE(SUM(payments.debit), 0)'))
        { credit: credit.to_f, debit: debit.to_f }
      end

      def running(values)
        total = 0.0
        values.map { |v| total += v.to_f }
      end

      def top_by_account_rows(column)
        account_name = Arel.sql("COALESCE(NULLIF(TRIM(accounts.title), ''), 'Unknown')")
        sum_sql = column == :debit ? 'COALESCE(SUM(payments.debit), 0)' : 'COALESCE(SUM(payments.credit), 0)'
        payments
          .joins(:account)
          .where(created_at: range.time_range)
          .group(account_name)
          .order(Arel.sql("#{sum_sql} DESC"))
          .limit(TOP_ACCOUNTS_LIMIT)
          .pluck(account_name, Arel.sql(sum_sql))
          .map { |name, sum| { name: name.to_s, value: sum.to_f } }
      end
    end
  end
end
