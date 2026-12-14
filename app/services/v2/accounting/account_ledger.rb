# frozen_string_literal: true

module V2
  module Accounting
    # The postings behind one line of the trial balance.
    #
    # Answers "where did this account's closing balance come from" by listing
    # every ledger line in the period with a running balance that STARTS at the
    # account's opening balance — so the last row's running balance equals the
    # closing balance the trial balance printed for it. If those two disagree
    # the drill-down is wrong, which makes this a check on the report as well
    # as an explanation of it.
    #
    # Same sign convention as TrialBalance: a posting's `amount` is positive
    # for a debit and negative for a credit.
    class AccountLedger
      Line = Struct.new(
        :date, :number, :subject, :journal_id, :posting_id,
        :debit, :credit, :running,
        keyword_init: true
      )

      def self.call(...) = new(...).call

      def initialize(account:, from_date:, to_date:)
        @account   = account
        @from_date = from_date
        @to_date   = to_date
      end

      def call
        running = opening
        lines = postings.map do |posting|
          # raw_amount, NOT amount. Keepr::Posting#amount is defined as
          # `raw_amount.try(:abs)` — it returns the magnitude and throws the
          # sign away, because the gem carries the side separately in #side.
          # Reading `amount` here made every credit look like a debit: the Cash
          # ledger showed a rent payment as +65,000 and the running balance
          # closed at 296,100 against a true closing of 129,300. The SQL
          # aggregates in TrialBalance were never affected because they sum the
          # column directly rather than going through the getter.
          amount = posting.raw_amount.to_f
          running += amount
          journal = posting.keepr_journal

          Line.new(
            date: journal&.date,
            number: journal&.number,
            subject: journal&.subject,
            journal_id: journal&.id,
            posting_id: posting.id,
            debit: (amount.positive? ? amount : 0.0),
            credit: (amount.negative? ? -amount : 0.0),
            running: running
          )
        end

        {
          account: account,
          opening: opening,
          lines: lines,
          closing: running,
          total_debit: lines.sum(&:debit),
          total_credit: lines.sum(&:credit)
        }
      end

      private

      attr_reader :account, :from_date, :to_date

      def opening
        @opening ||= begin
          return 0.0 if from_date.blank?

          base.where(keepr_journals: { date: ...from_date }).sum(:amount).to_f
        end
      end

      # Ordered by journal date, then id, so the running balance accumulates in
      # a stable order — two journals on the same date would otherwise be able
      # to swap places between requests and produce different intermediate
      # running balances for the same data.
      def postings
        scope = base
        scope = scope.where(keepr_journals: { date: from_date.. }) if from_date.present?
        scope = scope.where(keepr_journals: { date: ..to_date })   if to_date.present?
        scope.includes(:keepr_journal)
             .order(Arel.sql('keepr_journals.date ASC, keepr_journals.id ASC, keepr_postings.id ASC'))
      end

      # merge(KeeprJournal.all) applies acts_as_paranoid's default scope, so
      # postings whose journal was soft-deleted are excluded — matching what
      # TrialBalance counts.
      #
      # `.unscope(:order)` because Keepr::Journal declares
      # `default_scope { order(date: :desc, id: :desc) }`, which merges in and
      # takes precedence over the ascending order this class asks for. Left in,
      # the ledger ran newest-first while the running balance accumulated
      # oldest-first, so every intermediate figure was wrong.
      def base
        Keepr::Posting.joins(:keepr_journal)
                      .merge(KeeprJournal.all.unscope(:order))
                      .where(keepr_account_id: account.id)
      end
    end
  end
end
