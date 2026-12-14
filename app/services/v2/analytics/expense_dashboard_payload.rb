# frozen_string_literal: true

module V2
  module Analytics
    # JSON for the v2 expense summary charts.
    #
    # Every panel reports for ONE date range — the page's hero picker, a
    # SummaryRange built from ?range= (or from/to). The per-panel period tabs
    # are gone: the cards, the credit/debit chart, the comparison, the type
    # splits and the trend all cover the same window, and the comparison is
    # against the period just before it.
    class ExpenseDashboardPayload
      def self.call(request_params: {})
        new(request_params: request_params).call
      end

      def self.summary_cards
        new.summary_cards
      end

      def self.committed_vouchers
        new.committed_vouchers
      end

      def initialize(request_params: {})
        raw = if request_params.respond_to?(:to_unsafe_h)
                request_params.to_unsafe_h
              else
                request_params.to_h
              end
        @p = raw.with_indifferent_access
      end

      # The page's date range. All time starts at the first ledger posting.
      def range
        @range ||= SummaryRange.from_params(@p, earliest: -> { ledger_first_date })
      end

      def call
        sides = ledger_bucketed(range)
        {
          range: range.to_h,
          # Spend trend: total (debit + credit) per bucket of the range.
          expense_analytics: {
            series: range.labels.each_with_index.map { |x, i| { x: x, y: sides[:debit][i] + sides[:credit][i] } }
          },
          credit_debit: {
            cards: credit_debit_cards,
            series: range.labels.each_with_index.map { |x, i| { x: x, debit: sides[:debit][i], credit: sides[:credit][i] } },
            by_type: credit_debit_by_type
          },
          expense_by_type: expense_by_type_rows,
          # Spend performance: the range against the period before it, bucket
          # for bucket. previous is nil for All time.
          comparison: { data: comparison_data(sides) },
          committed: committed_vouchers
        }
      end

      # Expense vouchers that have not been billed yet.
      #
      # A voucher is a commitment, not a posting. It reaches the ledger only
      # once a bill is added against it ("Add bill" creates an Expense, whose
      # ExpenseEntry writes the Payment row) -- so a BILLED voucher is already
      # inside credit_debit and must not be counted again. On the live data
      # voucher EV-0003's 100,000 arrived exactly that way, via expense_id 1.
      #
      # An UN-billed voucher is in no other figure on this screen. Reporting it
      # separately keeps the ledger totals honest while making the commitment
      # visible, rather than either inflating credit or hiding the money.
      #
      # Billed-ness is decided by whether the voucher's bill still exists AND
      # by whether its money is already sitting on the ledger.
      #
      # The second test is not redundant. A bill can be hard-deleted after it
      # posted: EV-0003 was billed (expense_id 1), its entry wrote the 100,000
      # credit payment, and the bill and entry were then both hard-deleted --
      # leaving that payment on the ledger with nothing to join back to. A
      # bill-existence check alone therefore calls that voucher un-billed and
      # double-reports money the strip already counts.
      #
      # Matching on amount is a heuristic, but it is applied only to the orphan
      # set (payments whose parent entry is gone), never to live entries, so a
      # separate voucher of the same value that posted normally is unaffected.
      # Public: _exec_strip renders this server-side alongside the cards.
      public def committed_vouchers
        rows = ActiveRecord::Base.connection.select_rows(<<~SQL)
          SELECT COUNT(*),
                 COALESCE(SUM(eev.credit), 0),
                 COALESCE(SUM(eev.debit), 0)
            FROM expense_entry_vouchers eev
            JOIN expense_vouchers ev ON ev.id = eev.expense_voucher_id
           WHERE eev.deleted_at IS NULL
             AND ev.deleted_at IS NULL
             AND NOT EXISTS (
                   SELECT 1 FROM expenses x
                    WHERE x.expense_voucher_id = ev.id
                      AND x.deleted_at IS NULL
                 )
             AND NOT EXISTS (
                   SELECT 1
                     FROM payments p
                     LEFT JOIN expense_entries e ON e.id = p.paymentable_id
                    WHERE p.paymentable_type = 'ExpenseEntry'
                      AND e.id IS NULL
                      AND p.credit = eev.credit
                 )
        SQL
        count, credit, debit = Array(rows.first)
        {
          unbilled_count: count.to_i,
          unbilled_credit: credit.to_f,
          unbilled_debit: debit.to_f
        }
      end

      def summary_cards
        t = tz.today
        this_month_total = month_total_expense_sum(t.year, t.month)
        prev = t.beginning_of_month - 1.day
        last_month_total = month_total_expense_sum(prev.year, prev.month)
        this_month_paid = month_paid_expense_sum(t.year, t.month)
        last_month_paid = month_paid_expense_sum(prev.year, prev.month)
        this_month_unpaid = month_unpaid_expense_sum(t.year, t.month)
        last_month_unpaid = month_unpaid_expense_sum(prev.year, prev.month)
        cur_week_start = t.beginning_of_week
        prev_week_start = cur_week_start - 7.days
        this_week_total = week_total_expense_sum(cur_week_start)
        last_week_total = week_total_expense_sum(prev_week_start)
        {
          this_month_total: this_month_total,
          last_month_total: last_month_total,
          vs_last_month_percent: percent_change(this_month_total, last_month_total),
          this_week_total: this_week_total,
          last_week_total: last_week_total,
          vs_last_week_percent: percent_change(this_week_total, last_week_total),
          # paid/unpaid here mean debit/credit on the union ledger; the old
          # ExpenseEntry.sum(:credit) was 0 on every row (see the ledger note
          # below) and ExpenseEntry.sum(:amount) missed the orphan postings.
          paid_total: ledger_debit_total,
          this_month_paid: this_month_paid,
          last_month_paid: last_month_paid,
          paid_vs_last_month_percent: percent_change(this_month_paid, last_month_paid),
          unpaid_total: ledger_credit_total,
          this_month_unpaid: this_month_unpaid,
          last_month_unpaid: last_month_unpaid,
          unpaid_vs_last_month_percent: percent_change(this_month_unpaid, last_month_unpaid)
        }
      end

      private

      def tz
        Time.zone
      end

      def percent_change(current, previous)
        return 0.0 if previous.to_f.zero?

        ((current - previous) / previous.to_f * 100).round(1)
      end

      def month_total_expense_sum(year, month)
        month_expense_sum(year, month)
      end

      def ledger_debit_total
        credit_debit_totals[:debit]
      end

      def ledger_credit_total
        credit_debit_totals[:credit]
      end

      # "paid" is the debit side, "unpaid" the credit side, both off the union
      # ledger so they add up to the period total above them.
      def month_paid_expense_sum(year, month)
        credit_debit_for(month_range(year, month))[:debit]
      end

      def month_unpaid_expense_sum(year, month)
        credit_debit_for(month_range(year, month))[:credit]
      end

      def week_total_expense_sum(week_start)
        ledger_total_between(week_start.in_time_zone.beginning_of_day,
                             (week_start + 6.days).in_time_zone.end_of_day)
      end

      # Total spend for a period = debit + credit on the union ledger.
      #
      # These used to sum ExpenseEntry.amount alone, which is only the part of
      # the spend that has no payment plus the linked half -- it silently
      # excluded the postings whose entry has since been deleted, and every
      # credit. That is why Spend Performance/Momentum/Trend disagreed with the
      # Credit vs Debit panels on the same screen. One ledger, one answer.
      # Goes through the memoised credit_debit_for so a period asked for both
      # its total and its two sides costs one query, not three.
      def ledger_total_between(from, to)
        sides = credit_debit_for(from..to)
        sides[:debit] + sides[:credit]
      end

      def month_expense_sum(year, month)
        start = Date.new(year, month, 1)
        ledger_total_between(start.in_time_zone.beginning_of_day,
                             start.end_of_month.in_time_zone.end_of_day)
      end

      # Paid = debit/cash entries (amount); unpaid = credit/payable entries (credit).
      def expense_status
        paid = ExpenseEntry.sum(:amount).to_f
        unpaid = ExpenseEntry.sum(:credit).to_f
        { paid: paid, unpaid: unpaid, total: paid + unpaid }
      end

      # ---- Credit / debit ledger --------------------------------------------
      # Sourced from Payment, NOT from ExpenseEntry.credit.
      #
      # ExpenseEntry.credit is 0 on every row (checked 2026-09-08, 691 of 691),
      # because ExpenseEntry#create_max_expense moves any credit into
      # max_credit and zeroes the column. Summing it gives a 100/0 split that
      # looks like a finding but is an artefact of that write path.
      #
      # The two-sided ledger is the Payment row that
      # ExpenseEntry#modify_account_balance writes for each entry, which
      # carries debit and credit as posted. Scoped to paymentable_type
      # 'ExpenseEntry' so this stays the expense ledger rather than the whole
      # cash book (which also holds PurchaseSaleDetail and Order rows).
      #
      # But Payment ALONE is not the whole spend, and using it alone was
      # under-reporting this screen by 3.2M. modify_account_balance returns
      # early unless account_id? is true, so the 200 live entries with no
      # account never get a Payment row at all. Meanwhile 67 payments point at
      # entries that have since been hard-deleted. Neither table is complete on
      # its own:
      #
      #   entries with a payment (491)  2,267,236 Dr      250 Cr  (payments)
      #   entries with no payment (200) 3,228,662 Dr        0 Cr  (entries)
      #   payments whose entry is gone (68) 356,392 Dr 100,000 Cr (payments)
      #   -------------------------------------------------------------------
      #   total (759 rows)              5,852,290 Dr  100,250 Cr
      #
      # No double counting: there is at most one payment per entry, and a
      # payment's debit always equals its entry's amount (0 mismatches over the
      # 491 linked pairs). So the first two lines partition
      # ExpenseEntry.sum(:amount) = 5,495,898 exactly, and the orphan postings
      # are the only addition on top of it. All verified 2026-09-08.
      #
      # The orphan count is 68 in SQL but 67 via
      # `where.not(paymentable_id: ExpenseEntry.select(:id))` -- NOT IN with a
      # NULL in the subquery drops a row. Another reason this is raw SQL.
      #
      # LEDGER_SQL is therefore the union of both halves, and every grain below
      # reads it so the whole screen agrees. An entry with no payment is a
      # debit for its amount -- that is what "paid out, unposted" means here.
      LEDGER_SQL = <<~SQL.freeze
        SELECT COALESCE(p.transaction_at, p.created_at) AS at,
               COALESCE(p.debit, 0)  AS debit,
               COALESCE(p.credit, 0) AS credit,
               e.expense_type_id     AS expense_type_id
          FROM payments p
          LEFT JOIN expense_entries e ON e.id = p.paymentable_id
         WHERE p.paymentable_type = 'ExpenseEntry'
        UNION ALL
        SELECT e.created_at            AS at,
               COALESCE(e.amount, 0)   AS debit,
               0                       AS credit,
               e.expense_type_id       AS expense_type_id
          FROM expense_entries e
          LEFT JOIN payments p
            ON p.paymentable_id = e.id AND p.paymentable_type = 'ExpenseEntry'
         WHERE p.id IS NULL
      SQL

      # Every ledger query goes through here so the union is defined once.
      # Returns rows of [debit, credit] aggregates for an arbitrary grouping.
      def ledger_pluck(select_sql, where_sql: nil, binds: [], group_sql: nil)
        sql = +"SELECT #{select_sql} FROM (#{LEDGER_SQL}) led"
        sql << " WHERE #{where_sql}" if where_sql
        sql << " GROUP BY #{group_sql}" if group_sql
        ActiveRecord::Base.connection.select_rows(
          ActiveRecord::Base.sanitize_sql_array([sql, *binds])
        )
      end

      RANGE_WHERE = 'led.at BETWEEN ? AND ?'

      # Memoised: the strip reads the grand totals three times (total, debit,
      # credit) and each read otherwise scanned the whole union.
      def credit_debit_totals
        @credit_debit_totals ||= begin
          row = ledger_pluck('COALESCE(SUM(led.debit), 0), COALESCE(SUM(led.credit), 0)').first
          debit, credit = Array(row).map(&:to_f)
          { debit: debit, credit: credit, net: debit - credit }
        end
      end

      # Public: _exec_strip renders these server-side, for the page's range,
      # with the previous period's figures for the deltas.
      public def credit_debit_cards
        cur = credit_debit_for(range.time_range)
        prev = range.previous && credit_debit_for(range.previous.time_range)
        total = cur[:debit] + cur[:credit]

        {
          debit: cur[:debit],
          credit: cur[:credit],
          total: total,
          daily_average: total / range.days,
          previous_debit: prev && prev[:debit],
          previous_credit: prev && prev[:credit],
          previous_total: prev && (prev[:debit] + prev[:credit]),
          debit_change_pct: prev && SummaryRange.change_pct(cur[:debit], prev[:debit]),
          credit_change_pct: prev && SummaryRange.change_pct(cur[:credit], prev[:credit]),
          total_change_pct: prev && SummaryRange.change_pct(total, prev[:debit] + prev[:credit])
        }
      end

      # Debit and credit per bucket of a range: hourly for a one-day range,
      # otherwise per day folded into the range's buckets.
      def ledger_bucketed(r)
        window = r.time_range
        if r.bucket == :hour
          rows = ledger_pluck(
            'HOUR(led.at), COALESCE(SUM(led.debit), 0), COALESCE(SUM(led.credit), 0)',
            where_sql: RANGE_WHERE, binds: [window.first, window.last], group_sql: 'HOUR(led.at)'
          )
          by_h = rows.each_with_object({}) { |(h, dr, cr), m| m[h.to_i] = [dr.to_f, cr.to_f] }
          {
            debit: r.buckets.map { |b| (by_h[b[:key]] || [0.0, 0.0])[0] },
            credit: r.buckets.map { |b| (by_h[b[:key]] || [0.0, 0.0])[1] }
          }
        else
          rows = ledger_pluck(
            'DATE(led.at), COALESCE(SUM(led.debit), 0), COALESCE(SUM(led.credit), 0)',
            where_sql: RANGE_WHERE, binds: [window.first, window.last], group_sql: 'DATE(led.at)'
          )
          {
            debit: r.bucketize(rows.to_h { |d, dr, _cr| [d.to_s, dr.to_f] }),
            credit: r.bucketize(rows.to_h { |d, _dr, cr| [d.to_s, cr.to_f] })
          }
        end
      end

      def comparison_data(sides)
        current = sides[:debit].zip(sides[:credit]).map { |dr, cr| dr + cr }
        previous =
          if range.previous
            prev = ledger_bucketed(range.previous)
            range.fit(prev[:debit].zip(prev[:credit]).map { |dr, cr| dr + cr }, current.size)
          end
        { categories: range.labels, current: current, previous: previous }
      end

      def ledger_first_date
        ledger_pluck('MIN(led.at)').first&.first&.to_date
      end

      def month_range(year, month)
        start = Date.new(year, month, 1)
        start.in_time_zone.beginning_of_day..start.end_of_month.in_time_zone.end_of_day
      end

      # Memoised per range: summary_cards asks each month for its total, its
      # debit and its credit separately, and the strip's two months plus two
      # weeks otherwise cost a dozen identical scans of the union.
      def credit_debit_for(range)
        key = [range.first, range.last]
        @credit_debit_for ||= {}
        @credit_debit_for[key] ||= begin
          row = ledger_pluck(
            'COALESCE(SUM(led.debit), 0), COALESCE(SUM(led.credit), 0)',
            where_sql: RANGE_WHERE, binds: [range.first, range.last]
          ).first
          debit, credit = Array(row).map(&:to_f)
          { debit: debit, credit: credit }
        end
      end

      # Credit vs debit split per expense type, within the page's range: which
      # categories are settled in cash and which are run on account.
      # Reads the same union ledger as every other grain, so this panel's
      # totals match the strip above it. The type comes from the entry: for a
      # payment via its join, for an unposted entry directly.
      #
      # Rows with no type land in "Unattributed" rather than being dropped.
      # That covers both an entry with no expense_type_id and a payment whose
      # entry has been hard-deleted -- 68 of the live payments are the latter,
      # and they hold the single largest credit posting (100,000). Dropping
      # them made this panel disagree with the strip. Checked 2026-09-08.
      # Memoised: both type panels read it (expense_by_type_rows derives from
      # this one), and it is the most expensive grouping on the page.
      def credit_debit_by_type
        return @credit_debit_by_type if @credit_debit_by_type

        window = range.time_range
        rows = ledger_pluck(
          'led.expense_type_id, COALESCE(SUM(led.debit), 0), COALESCE(SUM(led.credit), 0)',
          where_sql: RANGE_WHERE, binds: [window.first, window.last],
          group_sql: 'led.expense_type_id'
        )
        indexed = rows.each_with_object({}) { |(id, dr, cr), h| h[id] = [dr.to_f, cr.to_f] }

        typed = ExpenseType.order(:title).filter_map do |expense_type|
          dr, cr = indexed[expense_type.id]
          next if dr.nil?
          next if dr.zero? && cr.zero?

          { name: expense_type.title.to_s, debit: dr, credit: cr }
        end

        # Postings with no type: either the entry carries no expense_type_id,
        # or its parent entry is gone. Both are unattributable, so they share
        # one row rather than being dropped or invented into a category.
        other_debit, other_credit = indexed[nil]
        @credit_debit_by_type =
          if other_debit.nil? || (other_debit.zero? && other_credit.zero?)
            typed
          else
            typed + [{ name: 'Unattributed', debit: other_debit, credit: other_credit }]
          end
      end

      # Expense by Type: the same union ledger totalled per type, so this panel
      # and Credit / Debit by Type describe the same money. Derived from that
      # method rather than re-querying, which also keeps the "Unattributed" row
      # in both.
      def expense_by_type_rows
        credit_debit_by_type.map do |row|
          { name: row[:name], value: row[:debit] + row[:credit] }
        end
      end

    end
  end
end
