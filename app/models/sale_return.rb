# frozen_string_literal: true

# Sale Return voucher header.  Split out of Sale (where returns lived as
# kind: SaleReturn / OutWardReturn) into a dedicated table, mirroring the
# Purchase/Sale split.  Reuses the same VoucherHeader / VoucherChartData
# behaviour as Sale; the kind enum keeps the original integer mappings
# (SaleReturn=1, OutWardReturn=3) so backfilled rows stay valid.
class SaleReturn < ApplicationRecord
  include VoucherHeader
  include VoucherChartData
  include VoucherCode

  enum kind: { SaleReturn: 1, OutWardReturn: 3 }

  belongs_to :order, class_name: 'SaleOrder', optional: true

  # Optional link back to the source sale this return reverses.
  belongs_to :sale, optional: true

  has_many :sale_return_items, dependent: :destroy
  accepts_nested_attributes_for :sale_return_items,
                                reject_if: :check_rejectable?,
                                allow_destroy: true

  alias_method :line_items, :sale_return_items

  # Reverses a sale: the customer is credited with the goods' value and
  # debited with any refund paid. See VoucherHeader#ledger_debit_credit.
  def ledger_bill_on_debit?
    false
  end

  # No more of a product than the customer was sold, less what came back
  # already (and, from an invoice, than it carried). See VoucherReturnLimit.
  include VoucherReturnLimit

  # A product tracked by serial number takes one serial per unit returned, and
  # only a serial its product was sold with that has not come back already
  # (SerialStock#not_sold). See VoucherSerials.
  include VoucherSerials
  serials_checked_as 'sale_return', refused: 'Serial not sold, or already returned'

  # One line per product; more of it is that line's quantity.
  include VoucherSingleLinePerProduct

  # "Add payment": paying the customer back after the return was saved, tagged
  # ledger_books.sale_return_deposit_id = return id (LedgerBook#deposit_sale_return).
  # See VoucherDeposits; included after VoucherChartData, whose Paid card it adds to.
  include VoucherDeposits
  deposits_tagged_by :sale_return_deposit_id, inverse_of: :deposit_sale_return

  # The list's CSV columns (VoucherListExport).
  include VoucherListColumns

  # Every kind here is a return, and each takes later payments.
  def takes_deposits?
    true
  end

  # Paying the customer back debits them, the side the return's own refund
  # takes (VoucherHeader#ledger_debit_credit); the money leaves the account.
  def deposit_ledger_side
    :debit
  end
end
