# frozen_string_literal: true

# "Add Deposit" on the split sales invoices and "Add payment" on purchases:
# further payments towards one voucher, booked as party ledger rows tagged
# ledger_books.sale_deposit_id / purchase_deposit_id = the voucher's id
# (VoucherDeposits, #deposit_ledger_books).
#
# The split-flow counterpart of SaleOtherPaymentsForPurchaseSale, which does
# the same for legacy sale vouchers through ledger_books.sale_other_payment.
# Same behaviour: the list's Paid and Balance include deposits, show and the
# printed invoice list them, and the edit form can correct each deposit's
# party, account and amount.
#
# Included by V2::Zerobase::PurchasesController (both lists, and the sales
# invoice pages) and V2::Pos::PurchasesController (the purchase pages), so
# everything here is a no-op unless the voucher model takes deposits.
module DepositsForVoucher
  extend ActiveSupport::Concern
  include QueuesBalanceJobs

  # The including controller runs load_deposits as a before_action of its own,
  # declared after the ones that set @model_name and @model_object.
  included do
    helper_method :deposit_new_path
  end

  private

  def deposit_model
    klass = @model_name.to_s.safe_constantize
    klass if klass.respond_to?(:deposits_supported?)
  end

  def deposits_enabled?
    deposit_model&.deposits_supported? || false
  end

  def load_deposits
    @deposits_enabled = deposits_enabled?
    @deposits         = @deposits_enabled ? @model_object.deposits : []
    @deposits_total   = @deposits.sum(&:deposit_amount)
  end

  # Per-row deposit sums for the page, and their total over the whole filtered
  # result (the index footer's totals cover every match, not just this page).
  # @deposits_enabled is what the shared voucher list checks: other lists
  # render it from controllers that do not include this concern.
  def load_deposit_index_totals(page_records, filtered)
    @deposit_sum_by_id = {}
    @total_deposits    = 0.0
    @deposits_enabled  = deposits_enabled?
    return unless @deposits_enabled

    model = deposit_model
    @deposit_sum_by_id = model.deposit_totals_for(page_records.map(&:id))
    @total_deposits    = LedgerBook.where(model.deposit_key => filtered.reorder(nil).select(:id))
                                   .sum(Arel.sql(VoucherDeposits::DEPOSIT_AMOUNT_SQL)).to_f
  end

  # The ledger entry form, opened on the side the deposit belongs on and tagged
  # to the voucher. The form returns to the page it was opened from.
  def deposit_new_path(voucher)
    side = voucher.deposit_ledger_side == :credit ? { Sjama: true } : { Sbenam: true }
    v2_route("new_v2_#{@pos_setting_sys_type_downcase}_ledger_book_path",
             voucher.class.deposit_key => voucher.id, sys_user_id: voucher.sys_user_id,
             account_id: voucher.account_id, **side)
  end

  # Applies the edit form's deposit rows (deposit_ledgers[i][id, sys_user_id,
  # account_id, amount]) inside the voucher update's transaction. Returns the
  # parties and accounts it touched, whose balances the caller re-runs once the
  # transaction commits.
  def apply_deposit_edits!(voucher)
    touched = { users: [], accounts: [] }
    return touched unless deposits_enabled?

    rows = deposit_edit_rows
    return touched if rows.empty?

    by_id = voucher.deposit_ledger_books.index_by(&:id)
    rows.each do |row|
      lb = by_id[row['id'].to_i]
      next unless lb

      before = [lb.sys_user_id, lb.account_id]
      lb.sys_user_id = row['sys_user_id'].to_i if row['sys_user_id'].to_i.positive?
      lb.account_id  = row['account_id'].to_i if row['account_id'].to_i.positive?
      # The amount stays on the side the row already uses (or the voucher's
      # side, for a row that somehow has neither).
      side = if lb.credit.to_f.positive? then :credit
             elsif lb.debit.to_f.positive? then :debit
             else voucher.deposit_ledger_side
             end
      amount    = [row['amount'].to_f, 0].max
      lb.credit = side == :credit ? amount : nil
      lb.debit  = side == :debit ? amount : nil
      next unless lb.changed?

      begin
        lb.save!
      rescue ActiveRecord::RecordInvalid => e
        voucher.errors.add(:base, "Deposit ##{lb.id}: #{e.record.errors.full_messages.to_sentence}")
        raise ActiveRecord::RecordInvalid, voucher
      end
      lb.update_account_balance

      touched[:users].concat([before.first, lb.sys_user_id])
      touched[:accounts].concat([before.last, lb.account_id])
    end
    touched[:users].compact.uniq.each { |id| LedgerBook.recalculate_running_balances_for_sys_user!(id) }
    touched.transform_values { |ids| ids.compact.uniq }
  end

  # Queued with the voucher's own, once the save has committed (QueuesBalanceJobs).
  def enqueue_deposit_jobs(touched)
    return unless touched

    queue_balance_jobs(sys_user_ids: touched[:users], account_ids: touched[:accounts])
  end

  def deposit_edit_rows
    nested = params[:deposit_ledgers]
    return [] if nested.blank?

    nested.to_unsafe_h.sort_by { |key, _| key.to_i }.filter_map do |_key, attrs|
      next unless attrs.is_a?(Hash) && attrs['id'].present?

      attrs.slice('id', 'sys_user_id', 'account_id', 'amount')
    end
  end
end
