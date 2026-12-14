# frozen_string_literal: true

# Purchase Return voucher header.  Split out of Purchase (where returns lived
# as kind: PurchaseReturn / InwardReturn) into a dedicated table, mirroring the
# Purchase/Sale split.  Reuses VoucherHeader / VoucherChartData; the kind enum
# keeps the original integer mappings (PurchaseReturn=1, InwardReturn=3) so
# backfilled rows stay valid.
class PurchaseReturn < ApplicationRecord
  include VoucherHeader
  include VoucherChartData
  include VoucherCode

  enum kind: { PurchaseReturn: 1, InwardReturn: 3 }

  belongs_to :order, class_name: 'PurchaseOrder', optional: true

  # Optional link back to the source purchase this return reverses
  # (reuses the existing purchase_id self-ref column).
  belongs_to :purchase, optional: true

  has_many :purchase_return_items, dependent: :destroy
  accepts_nested_attributes_for :purchase_return_items,
                                reject_if: :check_rejectable?,
                                allow_destroy: true

  alias_method :line_items, :purchase_return_items

  # Reverses a purchase: the supplier is debited with the goods' value and
  # credited with any money they pay back. See VoucherHeader#ledger_debit_credit.
  def ledger_bill_on_debit?
    true
  end

  # No more of a product than was bought from the supplier, less what went
  # back already (and, from an invoice, than it carried). See VoucherReturnLimit.
  include VoucherReturnLimit

  # A product tracked by serial number takes one serial per unit returned, and
  # only a serial of its product still in stock (SerialStock#not_in_stock).
  # See VoucherSerials.
  include VoucherSerials
  serials_checked_as 'purchase_return', refused: 'Serial not in stock'

  # One line per product; more of it is that line's quantity.
  include VoucherSingleLinePerProduct

  # "Add payment": the supplier paying the return back after it was saved,
  # tagged ledger_books.purchase_return_deposit_id = return id
  # (LedgerBook#deposit_purchase_return). See VoucherDeposits; included after
  # VoucherChartData, whose Paid card it adds to.
  include VoucherDeposits
  deposits_tagged_by :purchase_return_deposit_id, inverse_of: :deposit_purchase_return

  # The list's CSV columns (VoucherListExport).
  include VoucherListColumns

  # Every kind here is a return, and each takes later payments.
  def takes_deposits?
    true
  end

  # The supplier paying us back is credited to them, the side the return's own
  # amount takes (VoucherHeader#ledger_debit_credit); the money comes in.
  def deposit_ledger_side
    :credit
  end
end
