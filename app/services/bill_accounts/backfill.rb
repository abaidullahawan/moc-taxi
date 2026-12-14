# frozen_string_literal: true

module BillAccounts
  # Books the bill of every voucher saved before the Sale and Purchase accounts
  # existed (Account::BILL_ACCOUNTS) to its account, as saving it today would
  # (VoucherHeader#sync_bill_payment!): the voucher's #ledger_bill, on the
  # #bill_payment_side, to its #bill_account_id. Only live vouchers that have
  # their party ledger row and no bill payment yet; a voucher with a zero bill
  # gets none.
  #
  # The payments are written in bulk, without Payment's callbacks (each would
  # re-add the whole account), dated with the voucher's ledger row so the
  # account reads in date order. Then each account's running balance
  # (payments.amount) and its balance (accounts.amount) are worked out once.
  #
  # Can be repeated: a voucher that has its bill payment is skipped. A whole
  # tenant runs in one transaction (dry_run rolls it back).
  class Backfill
    MODELS = %w[Purchase PurchaseReturn Sale SaleReturn Settlement].freeze
    BATCH  = 1_000

    def initialize(connection: ApplicationRecord.connection)
      @conn   = connection
      @counts = Hash.new { |h, k| h[k] = 0 }
      @notes  = []
    end

    def run(dry_run: false)
      unless table?('accounts') && table?('payments') && table?('ledger_books')
        @notes << 'no accounts / payments / ledger_books tables; nothing to do'
        return summary
      end

      @conn.transaction do
        Account::BILL_ACCOUNT_IDS.each { |id| Account.bill_account!(id) }
        MODELS.each { |name| book_bills(name.constantize) }
        Account::BILL_ACCOUNT_IDS.each { |id| settle_account(id) }
        raise ActiveRecord::Rollback if dry_run
      end
      summary
    end

    private

    def summary
      { counts: @counts, notes: @notes }
    end

    def table?(name)
      @conn.data_source_exists?(name)
    end

    def ledger_column?(name)
      @conn.schema_cache.columns_hash('ledger_books').key?(name)
    end

    def book_bills(model)
      key = model.reflect_on_association(:ledger_book).foreign_key.to_s
      unless table?(model.table_name) && ledger_column?(key)
        @notes << "#{model.table_name}: no table or no ledger_books.#{key}; skipped"
        return
      end

      booked = Payment.where(paymentable_type: model.name, account_id: Account::BILL_ACCOUNT_IDS).select(:paymentable_id)
      model.where.not(id: booked).in_batches(of: BATCH) do |batch|
        vouchers = batch.includes(:sys_user).to_a
        ledger_dates = LedgerBook.where(key => vouchers.map(&:id)).group(key).minimum(:created_at)
        now = Time.current
        rows = vouchers.filter_map do |voucher|
          next unless ledger_dates.key?(voucher.id)

          bill = voucher.ledger_bill.round(5)
          if bill.zero?
            @counts["#{model.name}: zero bill, nothing booked"] += 1
            next
          end

          side = voucher.bill_payment_side
          @counts["#{model.name}: bills booked"] += 1
          {
            account_id: voucher.bill_account_id, paymentable_type: model.name, paymentable_id: voucher.id,
            debit: (bill if side == :debit), credit: (bill if side == :credit),
            comment: "#{voucher.kind.to_s.titleize} Voucher ##{voucher.id} bill || " \
                     "#{voucher.created_at.strftime('%d/%b/%y at %I:%M%p')}",
            created_at: ledger_dates[voucher.id], updated_at: now
          }
        end
        Payment.insert_all(rows) if rows.any?
      end
    end

    # The running balance each payment carries, then the account's own balance
    # (Account#recalculate_running_balances!).
    def settle_account(id)
      account = Account.bill_accounts.find(id)
      account.recalculate_running_balances!
      @counts["#{account.title} account balance"] = account.reload.amount.to_f.round(2)
    end
  end
end
