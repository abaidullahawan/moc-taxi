# frozen_string_literal: true

module V2
  module Analytics
    # Reconciles expense_entries against the payments they generate.
    #
    # WHY THIS IS A TRIAL BALANCE. Every ExpenseEntry is supposed to produce
    # exactly one Payment: ExpenseEntry#modify_account_balance runs after_create
    # and after_update and writes `payment.create(account_id:, debit: amount,
    # credit: credit)`. The Payment rows are what the account balances and the
    # expense summary are built from. So the entry table and the payment table
    # are two records of the same money, and they must agree — that
    # side-by-side check is the trial balance for this module.
    #
    # They do not agree on the live data (verified 2026-09-09):
    #
    #   693 entries      5,495,898 booked
    #   560 payments     2,623,627 debit
    #   200 entries with NO payment          3,228,662 never reached the ledger
    #    67 payments with NO entry             356,391 posted against rows that
    #                                                  no longer exist
    #
    # Both causes are known and specific:
    #
    #   * the 200 unpaid entries are exactly the rows with account_id IS NULL.
    #     modify_account_balance opens with `return if ... || !account_id?`, so
    #     an entry booked without an account silently never posts.
    #   * the 67 orphans point at expense_entry ids that are HARD-deleted (not
    #     acts_as_paranoid soft-deleted — checked). The payment outlived its
    #     parent, so the money is still on the account with nothing explaining
    #     it.
    #
    # Neither is visible anywhere else in the app, which is the point of the
    # report.
    class ExpensePaymentReconciliation
      # decimal(15,5) on payments, decimal(10,0) on entries; anything at or
      # above this is a real difference rather than float round-tripping.
      EPSILON = 0.005

      # One reconciliation line, with BOTH sides of both tables.
      #
      # An expense entry carries `amount` (the debit side) and `credit`; the
      # payment it writes carries `debit` and `credit`. Comparing only
      # amount-vs-debit, which this did at first, misses a whole class of
      # drift: entry #757 has credit NULL while its payment carries 250 credit,
      # so 250 of money coming back is recorded on the ledger and nowhere on
      # the entry. That row reconciled perfectly on the debit side and the
      # report called the pair balanced.
      Row = Struct.new(
        :status, :label, :count,
        :entry_debit, :entry_credit, :payment_debit, :payment_credit,
        :debit_difference, :credit_difference,
        :hint, :drill,
        keyword_init: true
      ) do
        def entry_total   = entry_debit + entry_credit
        def payment_total = payment_debit + payment_credit
        # The signed figure the Difference column prints: how much of this
        # row's money is on the entries but not the payments.
        def difference = (entry_debit - payment_debit) + (entry_credit - payment_credit)
        def balanced? = debit_difference.abs < EPSILON && credit_difference.abs < EPSILON
      end

      Result = Struct.new(
        :rows, :entry_debit, :entry_credit, :payment_debit, :payment_credit,
        :difference, :balanced,
        :entry_count, :payment_count, :from_date, :to_date,
        :unpaid_details, :orphan_details, :mismatch_details, :detail_limit,
        keyword_init: true
      ) do
        def balanced? = balanced
        def entry_total   = entry_debit + entry_credit
        def payment_total = payment_debit + payment_credit
        def debit_difference  = entry_debit - payment_debit
        def credit_difference = entry_credit - payment_credit
      end

      # How many offending rows are listed under each heading. A discrepancy
      # report has to name the rows to be actionable — "200 entries never
      # posted" is a finding, but only the ids let anyone fix it — while a
      # listing of every one of them would be a second full table on a page
      # that already has one. The count above each list says how many more
      # there are, and the listing links out for the rest.
      DETAIL_LIMIT = 25

      def self.call(...) = new(...).call

      # scope: the filtered ExpenseEntry relation the page is showing, so the
      #        reconciliation answers for the same window as the listing.
      def initialize(scope:, from_date: nil, to_date: nil)
        @scope     = scope
        @from_date = from_date
        @to_date   = to_date
      end

      def call
        rows = [matched_row, mismatch_row, unpaid_row, orphan_row].compact

        entry_debit    = matched[:entry_debit]   + unpaid[:debit]
        entry_credit   = matched[:entry_credit]  + unpaid[:credit]
        payment_debit  = matched[:payment_debit]  + orphans[:debit]
        payment_credit = matched[:payment_credit] + orphans[:credit]

        # Both sides must agree independently. Summing them into one figure
        # first would let a debit overstatement cancel a credit one and report
        # a balanced pair that is wrong on both columns.
        debit_diff  = entry_debit - payment_debit
        credit_diff = entry_credit - payment_credit

        Result.new(
          rows: rows,
          entry_debit: entry_debit,
          entry_credit: entry_credit,
          payment_debit: payment_debit,
          payment_credit: payment_credit,
          difference: debit_diff + credit_diff,
          balanced: debit_diff.abs < EPSILON && credit_diff.abs < EPSILON,
          entry_count: matched[:count] + unpaid[:count],
          payment_count: matched[:count] + orphans[:count],
          from_date: from_date,
          to_date: to_date,
          unpaid_details: unpaid_details,
          orphan_details: orphan_details,
          mismatch_details: mismatch_details,
          detail_limit: DETAIL_LIMIT
        )
      end

      private

      attr_reader :scope, :from_date, :to_date

      # Entries whose payment agrees on BOTH sides.
      def matched_row
        return nil if agreeing[:count].zero?

        Row.new(
          status: :ok,
          label: 'Posted and agreeing',
          count: agreeing[:count],
          entry_debit: agreeing[:entry_debit], entry_credit: agreeing[:entry_credit],
          payment_debit: agreeing[:payment_debit], payment_credit: agreeing[:payment_credit],
          debit_difference: 0.0, credit_difference: 0.0,
          hint: 'Entries whose payment matches on both debit and credit.',
          drill: nil
        )
      end

      # Entries WITH a payment whose figures do not match it.
      #
      # This row did not exist while the report compared only amount against
      # payment.debit: entry #757 carries no credit while its payment carries
      # 250, so it agreed on the only side being checked and was counted as
      # correct. The money is real and on the account.
      def mismatch_row
        return nil if mismatched[:count].zero?

        Row.new(
          status: :amount_mismatch,
          label: 'Posted but disagreeing',
          count: mismatched[:count],
          entry_debit: mismatched[:entry_debit], entry_credit: mismatched[:entry_credit],
          payment_debit: mismatched[:payment_debit], payment_credit: mismatched[:payment_credit],
          debit_difference: mismatched[:entry_debit] - mismatched[:payment_debit],
          credit_difference: mismatched[:entry_credit] - mismatched[:payment_credit],
          hint: 'The entry and its payment carry different figures. The ledger ' \
                'and the expense record disagree about the same transaction.',
          drill: :mismatch
        )
      end

      # Entries with no payment: booked as expenses, absent from the ledger.
      def unpaid_row
        return nil if unpaid[:count].zero?

        Row.new(
          status: :missing_payment,
          label: 'Booked but never posted',
          count: unpaid[:count],
          entry_debit: unpaid[:debit], entry_credit: unpaid[:credit],
          payment_debit: 0.0, payment_credit: 0.0,
          debit_difference: unpaid[:debit], credit_difference: unpaid[:credit],
          hint: 'Expense entries with no payment row — they never reached an ' \
                'account. Every one of these is missing its account.',
          drill: :unpaid
        )
      end

      # Payments whose expense entry is gone: on the ledger, unexplained.
      def orphan_row
        return nil if orphans[:count].zero?

        Row.new(
          status: :orphan_payment,
          label: 'Posted with no entry',
          count: orphans[:count],
          entry_debit: 0.0, entry_credit: 0.0,
          payment_debit: orphans[:debit], payment_credit: orphans[:credit],
          debit_difference: -orphans[:debit], credit_difference: -orphans[:credit],
          hint: 'Payment rows whose expense entry no longer exists. The money ' \
                'is on the account with nothing to explain it.',
          drill: :orphan
        )
      end

      # --- the queries -------------------------------------------------------

      # Entries joined to their payment, split by whether the two agree.
      #
      # `amount` is the entry's debit side and `credit` its credit side (see
      # ExpenseEntry#exactly_one_side_present); the payment carries `debit` and
      # `credit`. Both pairs are compared, and NULL is coalesced to 0 on every
      # one of them — entry #757 has credit NULL against a payment credit of
      # 250, and without the COALESCE that comparison is NULL rather than
      # false, so the row would fall out of both buckets and vanish from the
      # totals.
      AGREES_SQL = <<~SQL.squish
        ABS(COALESCE(expense_entries.amount, 0) - COALESCE(p.debit, 0)) < #{EPSILON}
        AND ABS(COALESCE(expense_entries.credit, 0) - COALESCE(p.credit, 0)) < #{EPSILON}
      SQL

      def agreeing   = @agreeing   ||= paired_totals(AGREES_SQL)
      def mismatched = @mismatched ||= paired_totals("NOT (#{AGREES_SQL})")

      def paired_totals(condition)
        r = entry_scope
            .joins("INNER JOIN payments p ON p.paymentable_type = 'ExpenseEntry' " \
                   'AND p.paymentable_id = expense_entries.id AND p.deleted_at IS NULL')
            .where(Arel.sql(condition))
            .pick(Arel.sql('COUNT(*)'),
                  Arel.sql('COALESCE(SUM(expense_entries.amount), 0)'),
                  Arel.sql('COALESCE(SUM(expense_entries.credit), 0)'),
                  Arel.sql('COALESCE(SUM(p.debit), 0)'),
                  Arel.sql('COALESCE(SUM(p.credit), 0)'))
        { count: r[0].to_i, entry_debit: r[1].to_f, entry_credit: r[2].to_f,
          payment_debit: r[3].to_f, payment_credit: r[4].to_f }
      end

      # Both buckets together, for the totals.
      def matched
        @matched ||= {
          count: agreeing[:count] + mismatched[:count],
          entry_debit: agreeing[:entry_debit] + mismatched[:entry_debit],
          entry_credit: agreeing[:entry_credit] + mismatched[:entry_credit],
          payment_debit: agreeing[:payment_debit] + mismatched[:payment_debit],
          payment_credit: agreeing[:payment_credit] + mismatched[:payment_credit]
        }
      end

      def unpaid
        @unpaid ||= begin
          r = entry_scope
              .joins("LEFT JOIN payments p ON p.paymentable_type = 'ExpenseEntry' " \
                     'AND p.paymentable_id = expense_entries.id AND p.deleted_at IS NULL')
              .where('p.id IS NULL')
              .pick(Arel.sql('COUNT(*)'),
                    Arel.sql('COALESCE(SUM(expense_entries.amount), 0)'),
                    Arel.sql('COALESCE(SUM(expense_entries.credit), 0)'))
          { count: r[0].to_i, debit: r[1].to_f, credit: r[2].to_f }
        end
      end

      # Orphans cannot be found from the entry scope — there is no entry to
      # scope from — so they are read from payments directly, with the same
      # date window applied to the payment's own created_at.
      #
      # NOT EXISTS against the undeleted entries, so a payment whose parent was
      # soft-deleted counts as an orphan too: acts_as_paranoid hides the entry
      # from the listing while the payment keeps affecting the account balance,
      # which is exactly the discrepancy worth surfacing.
      def orphans
        @orphans ||= begin
          r = orphan_scope.pick(Arel.sql('COUNT(*)'),
                                Arel.sql('COALESCE(SUM(payments.debit), 0)'),
                                Arel.sql('COALESCE(SUM(payments.credit), 0)'))
          { count: r[0].to_i, debit: r[1].to_f, credit: r[2].to_f }
        end
      end

      # One definition, used by both the total and the listing, so the count in
      # the summary row can never disagree with the rows listed under it.
      def orphan_scope
        rel = Payment.where(paymentable_type: 'ExpenseEntry')
                     .where('NOT EXISTS (SELECT 1 FROM expense_entries e ' \
                            'WHERE e.id = payments.paymentable_id AND e.deleted_at IS NULL)')
        rel = rel.where(created_at: from_date..) if from_date.present?
        rel = rel.where(created_at: ..to_date)   if to_date.present?
        rel
      end

      # --- the offending rows themselves -------------------------------------

      # The entries that never posted, largest first. Ordered by amount rather
      # than by date because the figure is what makes one worth chasing before
      # another, and the list is capped.
      #
      # expense_type and account are LEFT joined: these rows are precisely the
      # ones missing an account, so an inner join would return nothing at all.
      UnpaidDetail = Struct.new(:id, :amount, :credit, :comment, :expense_type,
                                :account, :created_at, keyword_init: true)

      def unpaid_details
        @unpaid_details ||= begin
          return [] if unpaid[:count].zero?

          entry_scope
            .joins("LEFT JOIN payments p ON p.paymentable_type = 'ExpenseEntry' " \
                   'AND p.paymentable_id = expense_entries.id AND p.deleted_at IS NULL')
            .joins('LEFT JOIN expense_types et ON et.id = expense_entries.expense_type_id')
            .joins('LEFT JOIN accounts a ON a.id = expense_entries.account_id')
            .where('p.id IS NULL')
            .order(Arel.sql('expense_entries.amount DESC'))
            .limit(DETAIL_LIMIT)
            .pluck(Arel.sql('expense_entries.id'), Arel.sql('expense_entries.amount'),
                   Arel.sql('expense_entries.credit'), Arel.sql('expense_entries.comment'),
                   Arel.sql('et.title'), Arel.sql('a.title'),
                   Arel.sql('expense_entries.created_at'))
            .map do |id, amount, credit, comment, type, account, created_at|
              UnpaidDetail.new(
                id: id, amount: amount.to_f, credit: credit.to_f, comment: comment,
                expense_type: type, account: account, created_at: created_at
              )
            end
        end
      end

      # The payments left behind. `entry_id` is the paymentable_id they still
      # point at — the row that is gone — which is the one piece of information
      # that makes an orphan traceable, so it is surfaced rather than hidden.
      OrphanDetail = Struct.new(:id, :entry_id, :debit, :credit, :comment,
                                :account, :created_at, keyword_init: true)

      def orphan_details
        @orphan_details ||= begin
          return [] if orphans[:count].zero?

          orphan_scope
            .joins('LEFT JOIN accounts a ON a.id = payments.account_id')
            .order(Arel.sql('payments.debit DESC'))
            .limit(DETAIL_LIMIT)
            .pluck(Arel.sql('payments.id'), Arel.sql('payments.paymentable_id'),
                   Arel.sql('payments.debit'), Arel.sql('payments.credit'),
                   Arel.sql('payments.comment'), Arel.sql('a.title'),
                   Arel.sql('payments.created_at'))
            .map do |id, entry_id, debit, credit, comment, account, created_at|
              OrphanDetail.new(
                id: id, entry_id: entry_id, debit: debit.to_f, credit: credit.to_f,
                comment: comment, account: account, created_at: created_at
              )
            end
        end
      end

      # The rows where the entry and its payment disagree, worst first.
      # Both sides of both tables are carried so the reader can see WHICH
      # column drifted rather than just that something did.
      MismatchDetail = Struct.new(:id, :payment_id, :entry_debit, :entry_credit,
                                  :payment_debit, :payment_credit, :comment,
                                  :account, :created_at, keyword_init: true) do
        def debit_difference  = entry_debit - payment_debit
        def credit_difference = entry_credit - payment_credit
      end

      def mismatch_details
        @mismatch_details ||= begin
          return [] if mismatched[:count].zero?

          entry_scope
            .joins("INNER JOIN payments p ON p.paymentable_type = 'ExpenseEntry' " \
                   'AND p.paymentable_id = expense_entries.id AND p.deleted_at IS NULL')
            .joins('LEFT JOIN accounts a ON a.id = expense_entries.account_id')
            .where(Arel.sql("NOT (#{AGREES_SQL})"))
            .order(Arel.sql(
              'ABS(COALESCE(expense_entries.amount,0) - COALESCE(p.debit,0)) + ' \
              'ABS(COALESCE(expense_entries.credit,0) - COALESCE(p.credit,0)) DESC'
            ))
            .limit(DETAIL_LIMIT)
            .pluck(Arel.sql('expense_entries.id'), Arel.sql('p.id'),
                   Arel.sql('COALESCE(expense_entries.amount, 0)'),
                   Arel.sql('COALESCE(expense_entries.credit, 0)'),
                   Arel.sql('COALESCE(p.debit, 0)'), Arel.sql('COALESCE(p.credit, 0)'),
                   Arel.sql('expense_entries.comment'), Arel.sql('a.title'),
                   Arel.sql('expense_entries.created_at'))
            .map do |id, pid, ed, ec, pd, pc, comment, account, created_at|
              MismatchDetail.new(
                id: id, payment_id: pid,
                entry_debit: ed.to_f, entry_credit: ec.to_f,
                payment_debit: pd.to_f, payment_credit: pc.to_f,
                comment: comment, account: account, created_at: created_at
              )
            end
        end
      end

      # The listing's filters, minus any select/order/include that would fight
      # the aggregate.
      def entry_scope
        scope.unscope(:select, :order, :includes)
      end
    end
  end
end
