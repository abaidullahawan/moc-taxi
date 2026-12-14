# frozen_string_literal: true

module V2
  module Accounting
    # Trial balance over the Keepr double-entry ledger.
    #
    # Reads the project's existing accounting data and nothing else:
    #
    #   KeeprAccount  the chart of accounts (number, name, kind, hierarchy)
    #   KeeprJournal  the journal entries, carrying the posting DATE
    #   Keepr::Posting the ledger lines, one signed decimal per line
    #
    # No balances are stored, cached or duplicated here — every figure is
    # derived from the postings on each call, so the report cannot drift from
    # the ledger it reports on.
    #
    # SIGN CONVENTION. Keepr stores one signed `amount` per posting and defines
    # (lib/keepr/posting.rb) `debits` as amount >= 0 and `credits` as amount <
    # 0. So a debit is positive, a credit is negative, and the two sides of a
    # journal sum to zero. Everything below follows that; a credit is reported
    # as a positive figure in the Credit column by negating it once, at the
    # point of display.
    #
    # NORMAL BALANCE. A trial balance shows each account's closing balance on
    # the side it normally carries:
    #
    #   asset, expense              debit-normal   -> net > 0 goes in Debit
    #   liability, equity, revenue  credit-normal  -> net < 0 goes in Credit
    #
    # An account whose net lands on the opposite side (a contra balance —
    # an overdrawn cash account, say) is NOT flipped or hidden; it is placed on
    # the side its sign actually puts it. Forcing it onto its normal side would
    # make the totals agree while misstating the account, which is the one
    # thing a trial balance must never do.
    class TrialBalance
      # Rounding tolerance for the balanced/not-balanced verdict. Postings are
      # decimal(8,2), so a real imbalance is at least 0.01; this only absorbs
      # float round-tripping through to_f.
      EPSILON = 0.005

      # Kinds whose balance normally sits on the debit side. KeeprAccount
      # declares `enum :kind, %i[asset liability revenue expense equity]`, so
      # these are the enum's own string values.
      DEBIT_NORMAL_KINDS = %w[asset expense].freeze

      # What each kind is called in the report. Keyed on the enum value.
      KIND_LABELS = {
        'asset' => 'Asset',
        'liability' => 'Liability',
        'equity' => 'Equity / Capital',
        'revenue' => 'Revenue',
        'expense' => 'Expense'
      }.freeze

      # One line of the report.
      #
      # opening / period / closing are signed nets (debit-positive). debit and
      # credit are the presentation columns: exactly one of them is non-zero.
      Row = Struct.new(
        :id, :code, :number, :name, :kind, :kind_label,
        :opening, :period_debit, :period_credit, :closing,
        :debit, :credit, :entry_count,
        keyword_init: true
      ) do
        def zero_activity? = period_debit.zero? && period_credit.zero?
        def zero_balance?  = closing.abs < EPSILON
      end

      Result = Struct.new(
        :rows, :total_debit, :total_credit, :difference, :balanced,
        :from_date, :to_date, :account_count, :unbalanced_journals, :warnings,
        keyword_init: true
      ) do
        def balanced? = balanced
        def any? = rows.any?
      end

      def self.call(...) = new(...).call

      # from_date / to_date are Dates. from_date may be nil, meaning "since the
      # beginning of the ledger" — then there is no opening balance to carry.
      def initialize(from_date:, to_date:, include_zero: false, kind: nil, query: nil)
        @from_date    = from_date
        @to_date      = to_date
        @include_zero = include_zero
        @kind         = kind.presence
        @query        = query.to_s.strip.presence
      end

      def call
        rows = build_rows
        rows = apply_filters(rows)

        total_debit  = rows.sum(&:debit)
        total_credit = rows.sum(&:credit)

        Result.new(
          rows: rows,
          total_debit: total_debit,
          total_credit: total_credit,
          difference: (total_debit - total_credit),
          balanced: (total_debit - total_credit).abs < EPSILON,
          from_date: from_date,
          to_date: to_date,
          account_count: rows.size,
          unbalanced_journals: unbalanced_journals,
          warnings: warnings
        )
      end

      private

      attr_reader :from_date, :to_date, :include_zero, :kind, :query

      def accounts
        @accounts ||= KeeprAccount.order(:number).to_a
      end

      # Every account's opening and period figures in three grouped queries,
      # not three per account. With 19 accounts the N+1 version would fire 57
      # queries for a report that needs 3, and it degrades linearly as the
      # chart of accounts grows.
      def build_rows
        accounts.map do |account|
          op   = opening_by_account[account.id].to_f
          dr   = period_debit_by_account[account.id].to_f
          cr   = period_credit_by_account[account.id].to_f
          # Credits are stored negative, so the closing net is a plain sum.
          closing = op + dr + cr
          debit, credit = present_sides(closing)

          Row.new(
            id: account.id,
            code: account.code.presence || account.number.to_s,
            number: account.number,
            name: account.name,
            kind: account.kind,
            kind_label: KIND_LABELS.fetch(account.kind.to_s, account.kind.to_s.titleize),
            opening: op,
            period_debit: dr,
            # Reported positive, as a Credit column figure.
            period_credit: -cr,
            closing: closing,
            debit: debit,
            credit: credit,
            entry_count: entry_count_by_account[account.id].to_i
          )
        end
      end

      # Which column the closing balance is printed in.
      #
      # Placed on the side the sign puts it, NOT on the account's normal side —
      # see the note at the top of the class. A zero balance prints as zero on
      # both sides rather than being forced onto one.
      def present_sides(closing)
        return [0.0, 0.0] if closing.abs < EPSILON

        closing.positive? ? [closing, 0.0] : [0.0, -closing]
      end

      # Balance carried in from everything strictly BEFORE the period.
      # Empty when no from_date is given: the report then starts at the
      # beginning of the ledger and there is nothing to carry.
      def opening_by_account
        @opening_by_account ||= begin
          return {} if from_date.blank?

          postings_scope
            .where(keepr_journals: { date: ...from_date })
            .group(:keepr_account_id)
            .sum(:amount)
        end
      end

      # Movement inside the period. Debits and credits are summed separately so
      # the report can show both columns of activity, not just the net.
      #
      # The range is inclusive of both endpoints: journals carry a `date`, not
      # a timestamp, so `date BETWEEN from AND to` already includes everything
      # posted on the closing day. Anything after to_date is excluded.
      def period_debit_by_account
        @period_debit_by_account ||=
          period_scope.debits.group(:keepr_account_id).sum(:amount)
      end

      def period_credit_by_account
        @period_credit_by_account ||=
          period_scope.credits.group(:keepr_account_id).sum(:amount)
      end

      def entry_count_by_account
        @entry_count_by_account ||= period_scope.group(:keepr_account_id).count
      end

      def period_scope
        scope = postings_scope
        scope = scope.where(keepr_journals: { date: from_date.. }) if from_date.present?
        scope = scope.where(keepr_journals: { date: ..to_date })   if to_date.present?
        scope
      end

      # acts_as_paranoid is on KeeprJournal, so merging its scope excludes
      # soft-deleted journals — a deleted journal's postings must not count.
      #
      # `.unscope(:order)` is required, not cosmetic: Keepr::Journal declares
      # `default_scope { order(date: :desc, id: :desc) }`, and MySQL running
      # under only_full_group_by rejects every GROUP BY here with "Expression
      # #1 of ORDER BY clause is not in GROUP BY clause". The ordering is
      # meaningless on an aggregate anyway.
      def postings_scope
        Keepr::Posting.joins(:keepr_journal).merge(KeeprJournal.all.unscope(:order))
      end

      def apply_filters(rows)
        rows = rows.select { |r| r.kind.to_s == kind } if kind
        rows = rows.reject { |r| r.zero_balance? && r.zero_activity? } unless include_zero

        if query
          q = query.downcase
          rows = rows.select do |r|
            r.name.to_s.downcase.include?(q) || r.code.to_s.downcase.include?(q) ||
              r.number.to_s.include?(q)
          end
        end

        rows
      end

      # Journals whose own postings do not sum to zero.
      #
      # A trial balance can only be trusted if the entries behind it are
      # themselves balanced, so this is surfaced rather than assumed. In a
      # healthy ledger it is empty; when it is not, the report says so instead
      # of printing a difference with no explanation.
      def unbalanced_journals
        @unbalanced_journals ||= begin
          scope = postings_scope
          scope = scope.where(keepr_journals: { date: from_date.. }) if from_date.present?
          scope = scope.where(keepr_journals: { date: ..to_date })   if to_date.present?

          nets = scope.group(:keepr_journal_id).sum(:amount)
          ids  = nets.select { |_id, net| net.to_f.abs >= EPSILON }.keys
          return [] if ids.empty?

          KeeprJournal.where(id: ids).order(:date).to_a
        end
      end

      # Conditions worth telling the user about that are not errors.
      def warnings
        list = []
        # Said explicitly rather than as a bare "no entries": the table below
        # is NOT empty in this case, it shows each account's balance carried
        # forward from before the range. Without the second clause those
        # figures look like stale or wrongly-filtered data.
        if entry_count_by_account.empty?
          list << if opening_by_account.any?
                    'No journal entries fall in this period — the balances below are carried ' \
                    'forward from before the start date.'
                  else
                    'No journal entries fall in the selected period.'
                  end
        end
        if from_date.present? && opening_by_account.empty?
          list << 'No transactions exist before the start date, so every opening balance is zero.'
        end
        list
      end
    end
  end
end
