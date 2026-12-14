# frozen_string_literal: true

# Further payments towards one voucher, made after it was saved: "Add Deposit"
# on a sales invoice, "Add payment" on a purchase, a return or a Damage /
# Settlement. Each is a party ledger row tagged with the voucher
# (ledger_books.sale_deposit_id / purchase_deposit_id / sale_return_deposit_id /
# purchase_return_deposit_id / settlement_deposit_id, LedgerBook#deposit_sale
# and friends), not part of the voucher's own amount. They count towards what is paid on the voucher everywhere it is
# shown (DepositsForVoucher), and post their own account payment as any party
# ledger row does (LedgerBook#posts_own_account_payment?).
#
#   include VoucherDeposits
#   deposits_tagged_by :sale_deposit_id, inverse_of: :deposit_sale
#
# The model says which side of the party's ledger a deposit lands on
# (#deposit_ledger_side).
module VoucherDeposits
  extend ActiveSupport::Concern

  # A deposit carries its amount on one side only (LedgerBook#deposit_amount),
  # so the two sides add up to it.
  DEPOSIT_AMOUNT_SQL = 'COALESCE(credit, 0) + COALESCE(debit, 0)'

  # The models that take them, by name (loaded on use).
  MODELS = %w[Sale Purchase SaleReturn PurchaseReturn Settlement].freeze

  class_methods do
    attr_reader :deposit_key

    def deposits_tagged_by(key, inverse_of:)
      @deposit_key = key.to_s
      has_many :deposit_ledger_books, class_name: 'LedgerBook', foreign_key: key, inverse_of: inverse_of
    end

    # The column arrives by migration and tenant schemas differ, so check this
    # tenant's schema (the schema cache is per connection, column_names is not).
    def deposits_supported?
      cache = LedgerBook.connection.schema_cache
      cache.data_source_exists?('ledger_books') && cache.columns_hash('ledger_books').key?(deposit_key)
    end

    # Deposit ledger rows made in `range` against vouchers that still exist.
    def deposit_ledger_scope(range)
      LedgerBook.where(created_at: range).where(deposit_key => select(:id))
    end

    # Fold deposits into the Paid (Debits) stat card, so the chart total
    # matches the amount + deposits the index shows (VoucherChartData).
    def voucher_extra_paid_grouped(filter)
      return {} unless deposits_supported?

      format = voucher_chart_date_format_for(filter)
      range  = voucher_chart_current_range_for(filter)

      deposit_ledger_scope(range)
        .group("DATE_FORMAT(created_at, '#{format}')")
        .sum(Arel.sql(DEPOSIT_AMOUNT_SQL))
        .transform_values(&:to_f)
    end

    def voucher_extra_paid_total(range)
      return 0.0 unless deposits_supported?

      deposit_ledger_scope(range).sum(Arel.sql(DEPOSIT_AMOUNT_SQL)).to_f
    end

    # Deposit totals for many vouchers at once: { voucher_id => amount }.
    def deposit_totals_for(ids)
      return {} unless deposits_supported?

      LedgerBook.where(deposit_key => ids).group(deposit_key).sum(Arel.sql(DEPOSIT_AMOUNT_SQL))
                .transform_values(&:to_f)
    end
  end

  # Whether this voucher takes later payments. A return kind kept on the sales
  # or purchases table does not; the return models say yes for every kind.
  def takes_deposits?
    !kind.to_s.include?('Return')
  end

  def deposits
    self.class.deposits_supported? ? deposit_ledger_books.order(:created_at, :id).to_a : []
  end

  def deposits_total
    deposits.sum(&:deposit_amount)
  end
end
