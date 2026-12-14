class KeeprAccount < Keepr::Account
    acts_as_paranoid
    belongs_to :parent, class_name: "Keepr::Account", optional: true
    has_many :children, class_name: "Keepr::Account", foreign_key: "parent_id"
    has_ancestry orphan_strategy: :restrict
    validates :code, presence: true, uniqueness: true

    if ActiveRecord.version >= Gem::Version.new('7.1')
        enum :kind, %i[asset liability revenue expense equity]
    else
        enum kind: %i[asset liability revenue expense equity]
    end
    # Kinds whose balance grows on the CREDIT side. Their signed balance
    # (SUM(amount)) is therefore negative when healthy, and the balance helpers
    # below negate it so a statement can print a positive figure.
    CREDIT_NORMAL_KINDS = %w[liability equity revenue].freeze

    scope :cash_flow_type, ->(type) {
        where("JSON_UNQUOTE(JSON_EXTRACT(extra_settings, '$.cash_flow')) = ?", type)
    }

    # Ransack 4 requires an explicit allowlist. ApplicationRecord restores the
    # old permit-everything behaviour app-wide, but this model descends from
    # Keepr::Account — a gem class — so it never inherited that and every sort
    # link and search on the index raised RuntimeError.
    #
    # Listed rather than reflected: `ancestry` is the materialised path the tree
    # is stored in, and sorting by it groups siblings under a parent id rather
    # than in any order a reader would expect, so it is deliberately absent.
    def self.ransackable_attributes(_auth_object = nil)
        %w[id number name kind code comment keepr_group_id created_at updated_at deleted_at]
    end

    def self.ransackable_associations(_auth_object = nil)
        %w[parent children keepr_postings]
    end
    # The account's own balance, in its kind's natural direction.
    #
    # The `case` used to test "ASSET" / "LIABILITY" / … in UPPERCASE, but
    # KeeprAccount.kinds is lowercase (asset, liability, revenue, expense,
    # equity), so no branch ever matched and every call fell through to the
    # `else` and returned 0 — which is why the accounts index and the trial
    # balance tree printed a zero against every row.
    #
    # `amount` is signed (debit positive, credit negative), so the balance is
    # SUM(amount); the old debit-minus-credit form double-counted, because
    # subtracting an already-negative credit sum adds it back. See the sign
    # note above #account_balance.
    def ancestry_balance(from_date: nil, to_date: nil)
        scope = keepr_postings.joins(:keepr_journal)
        scope = scope.where(keepr_journals: { date: from_date..to_date }) if from_date && to_date

        raw = scope.sum(:amount).to_f
        CREDIT_NORMAL_KINDS.include?(kind.to_s) ? -raw : raw
    end

    def subtree_balance(from_date: nil, to_date: nil)
        subtree.to_a.sum { |acc| acc.ancestry_balance(from_date: from_date, to_date: to_date) }
    end

    # SIGN CONVENTION — read this before touching the four methods below.
    #
    # Keepr stores a posting's signed value in `amount`: a debit is POSITIVE and
    # a credit is NEGATIVE. So `credits.sum(:amount)` already returns a negative
    # number, and the natural balance of an account is simply SUM(amount).
    #
    # These methods used to compute `debits.sum - credits.sum`, which subtracts
    # a negative and therefore ADDS the credits instead of removing them. Cash
    # (postings +48,500, +90,000, -65,000, -18,400, +74,200) nets to 129,300 but
    # was reported as 296,100 — every credit counted as a debit. That is what
    # made the balance sheet show assets of 512,100 against liabilities plus
    # equity of 74,200; netted properly the books balance exactly
    # (assets 165,300 = liabilities 74,200 + profit 91,100).
    #
    # Note this is the same trap as Keepr::Posting#amount, which returns
    # `raw_amount.try(:abs)` and throws the sign away — always read the signed
    # value, never a magnitude.
    #
    # The returned figure is the account's balance in DEBIT-POSITIVE terms:
    # positive for a debit-normal account carrying a debit balance (assets,
    # expenses), negative for a credit-normal one (liabilities, equity,
    # revenue). Callers that want a credit-normal account as a positive figure
    # negate it — see #natural_balance.
    def account_balance(from_date: nil, to_date: nil)
        scope = keepr_postings.joins(:keepr_journal)
        if from_date && to_date
          scope = scope.where("keepr_journals.date >= ? AND keepr_journals.date <= ?", from_date, to_date)
        end

        scope.sum(:amount).to_f
    end

    def balance_upto(to_date)
        keepr_postings
          .joins(:keepr_journal)
          .where("keepr_journals.date <= ?", to_date)
          .sum(:amount)
          .to_f
    end

    # The balance as the account's own kind reads it: positive means "more of
    # what this account is for". Assets and expenses are debit-normal, so they
    # pass through; liabilities, equity and revenue are credit-normal and are
    # negated, so a revenue account with credits of 174,500 reports +174,500
    # rather than -174,500.
    #
    # This is what a statement should print — a P&L showing revenue as a
    # negative number, or a balance sheet showing a liability as one, is
    # arithmetically defensible and completely unreadable.
    def natural_balance(from_date: nil, to_date: nil)
        raw = if to_date && from_date.nil?
                balance_upto(to_date)
              else
                account_balance(from_date: from_date, to_date: to_date)
              end

        CREDIT_NORMAL_KINDS.include?(kind.to_s) ? -raw : raw
    end

    # Money INTO this account is a debit (cash received increases cash, and an
    # increase to a debit-normal account is a debit). The two methods had this
    # the wrong way round: inflow returned the credits and outflow the debits,
    # so every cash-flow row reported its inflows and outflows swapped — and
    # inflow came back negative besides, because credits are stored negative.
    def inflow(from_date:, to_date:)
        dated_postings(from_date, to_date).debits.sum(:amount).to_f
    end

    def outflow(from_date:, to_date:)
        # Credits are stored negative; report the magnitude so a caller can
        # print "outflow 83,400" rather than "-83,400".
        -dated_postings(from_date, to_date).credits.sum(:amount).to_f
    end

    private

    def dated_postings(from_date, to_date)
        keepr_postings
          .joins(:keepr_journal)
          .where("keepr_journals.date >= ? AND keepr_journals.date <= ?", from_date, to_date)
    end
end