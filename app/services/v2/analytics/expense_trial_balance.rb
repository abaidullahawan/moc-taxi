# frozen_string_literal: true

module V2
  module Analytics
    # Trial balance for the expense entries listing.
    #
    # A trial balance lists every ledger head with its debit and credit
    # columns, and proves the two columns agree. Here the "heads" are the two
    # dimensions an expense entry is booked against — its expense type (what
    # the money was spent on) and its account (where the money came from) — so
    # the page offers both groupings over the same filtered set.
    #
    # THE SCOPE IS `left_joins`, DELIBERATELY, AND THIS IS THE POINT OF THE
    # SERVICE. The listing's own scope is
    #
    #   ExpenseEntry.joins(:expense_type, :account)
    #
    # which is an INNER join on both. 200 of the 693 live rows have a NULL
    # expense_type_id and a NULL account_id, and they carry 3,228,662 of the
    # 5,495,898 booked — 59% of the money. An inner join drops every one of
    # them without saying so. A trial balance that silently omits the majority
    # of the value is not a trial balance, so this reads the unfiltered table
    # and buckets the unlinked rows under an explicit "Unassigned" head rather
    # than dropping them. That is also why the balance check below can be
    # trusted: it is computed over the same complete set it displays.
    # Verified against the live one_stop data 2026-09-09.
    #
    # `amount` is the debit side and `credit` the credit side — see the model's
    # exactly_one_side_present validation. The `debit` column is a separate
    # denormalised copy that is only populated on some rows (2,267,236 of the
    # 5,495,898), so it is NOT used here; `amount` is the debit figure.
    class ExpenseTrialBalance
      # Rows with no expense_type / no account are bucketed under this label
      # rather than dropped. It is not a real record, so it gets no link.
      UNASSIGNED = 'Unassigned'

      # Two figures whose difference is under this are treated as agreeing.
      # amount is decimal(10,0) and credit decimal(10,0), so in practice the
      # sums are whole; the epsilon guards float round-tripping through to_f
      # rather than any expected fractional drift.
      EPSILON = 0.005

      Head = Struct.new(:label, :id, :count, :debit, :credit, :net, keyword_init: true) do
        def unassigned? = id.nil?
      end

      # scope: the Ransack result the listing is showing, so the trial balance
      #        answers for exactly what the filter bar selected.
      def self.call(scope:, group_by: 'expense_type')
        new(scope: scope, group_by: group_by).call
      end

      GROUPINGS = {
        'expense_type' => {
          table: 'expense_types', fk: 'expense_type_id',
          label: 'Expense type', heading: 'Expense head'
        },
        'account' => {
          table: 'accounts', fk: 'account_id',
          label: 'Account', heading: 'Account'
        }
      }.freeze

      DEFAULT_GROUPING = 'expense_type'

      def initialize(scope:, group_by: DEFAULT_GROUPING)
        @scope = scope
        # Whitelisted: the value is interpolated into the GROUP BY, so it must
        # never be attacker-controlled.
        @group_by = GROUPINGS.key?(group_by.to_s) ? group_by.to_s : DEFAULT_GROUPING
      end

      def call
        {
          group_by: @group_by,
          grouping_label: config[:label],
          heading: config[:heading],
          rows: rows,
          totals: totals,
          balanced: balanced?,
          difference: difference,
          unassigned_count: rows.select(&:unassigned?).sum(&:count)
        }
      end

      private

      attr_reader :scope, :group_by

      def config = GROUPINGS.fetch(group_by)

      # One grouped query, LEFT joined so unlinked rows survive and land in the
      # NULL bucket. `base` strips any select/order the caller's relation
      # carries, which would otherwise fight the GROUP BY.
      def rows
        @rows ||= begin
          table = config[:table]
          fk    = config[:fk]

          raw = scope.unscope(:select, :order, :includes, :joins)
                     .joins("LEFT OUTER JOIN #{table} ON #{table}.id = expense_entries.#{fk}")
                     .group("#{table}.id", "#{table}.title")
                     .pluck(
                       Arel.sql("#{table}.id"),
                       Arel.sql("#{table}.title"),
                       Arel.sql('COUNT(expense_entries.id)'),
                       Arel.sql('COALESCE(SUM(expense_entries.amount), 0)'),
                       Arel.sql('COALESCE(SUM(expense_entries.credit), 0)')
                     )

          heads = raw.map do |id, title, count, debit, credit|
            Head.new(
              label: id.nil? ? UNASSIGNED : title.presence || "##{id}",
              id: id,
              count: count.to_i,
              debit: debit.to_f,
              credit: credit.to_f,
              net: debit.to_f - credit.to_f
            )
          end

          # Biggest debit first — a trial balance is read for where the money
          # went, so the largest head belongs at the top. Unassigned sorts with
          # the rest on its own figure rather than being pinned; it is called
          # out by the banner above the table, not by its position.
          heads.sort_by { |h| -h.debit }
        end
      end

      def totals
        @totals ||= {
          count: rows.sum(&:count),
          debit: rows.sum(&:debit),
          credit: rows.sum(&:credit),
          net: rows.sum(&:net)
        }
      end

      # The coverage check.
      #
      # BE CLEAR ABOUT WHAT THIS DOES AND DOES NOT PROVE. Every expense entry
      # carries one figure on one side (the model's exactly_one_side_present),
      # so the debit and credit columns of this table are NOT expected to equal
      # each other — that identity belongs to the double-entry Payment rows,
      # not to the expense lines. Claiming "debits = credits" here would be
      # theatre.
      #
      # What this checks is coverage: Σ of the heads equals the filtered set's
      # own totals, i.e. no row fell out of the grouping. Because the grouping
      # is a LEFT JOIN it cannot normally drop rows, so this passes in normal
      # operation — it is a regression guard on the query, not a finding about
      # the data. It earns its place by being cheap and by failing loudly if
      # someone later "tidies" the LEFT JOIN into an inner one, which is the
      # exact bug this pane exists to correct.
      def difference
        @difference ||= begin
          set = scope.unscope(:select, :order, :includes, :joins)
          {
            debit: totals[:debit] - set.sum(:amount).to_f,
            credit: totals[:credit] - set.sum(:credit).to_f
          }
        end
      end

      def balanced?
        difference.values.all? { |d| d.abs < EPSILON }
      end
    end
  end
end
