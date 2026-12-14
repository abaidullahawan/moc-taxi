# frozen_string_literal: true

class Purchase < ApplicationRecord
  include VoucherHeader
  include VoucherChartData
  include VoucherCode

  enum kind: %i[Purchase PurchaseReturn InWard InwardReturn]

  belongs_to :order, class_name: 'PurchaseOrder', optional: true, inverse_of: :purchases

  has_many :purchase_items, dependent: :destroy
  accepts_nested_attributes_for :purchase_items,
                                reject_if: :check_rejectable?,
                                allow_destroy: true

  alias_method :line_items, :purchase_items

  # The supplier is owed the bill (credit) and debited with what we pay them;
  # a return kind reverses that. See VoucherHeader#ledger_debit_credit.
  def ledger_bill_on_debit?
    kind.to_s.include?('Return')
  end

  # A product tracked by serial number takes one serial per unit bought, and
  # a serial is one unit, bought once: refused when the system already has
  # it -- on another live purchase, sale, return or settlement, under any
  # product, even if that unit has since been sold (SerialStock#purchased).
  # See VoucherSerials.
  include VoucherSerials
  serials_checked_as 'purchase', refused: 'Serial already purchased or sold'

  # Keeps at least what its purchase returns took back, and is not archived
  # while one is live. See VoucherReturnFloor.
  include VoucherReturnFloor

  # One line per product; more of it is that line's quantity.
  include VoucherSingleLinePerProduct

  # "Add payment": further payments to the supplier towards a purchase, made
  # after it was saved, tagged ledger_books.purchase_deposit_id = purchase id
  # (LedgerBook#deposit_purchase). See VoucherDeposits; included after
  # VoucherChartData, whose Paid card it adds to.
  include VoucherDeposits
  deposits_tagged_by :purchase_deposit_id, inverse_of: :deposit_purchase

  # The list's CSV columns (VoucherListExport).
  include VoucherListColumns

  # Paying the supplier debits them, the side the purchase's own paid amount
  # takes (VoucherHeader#ledger_debit_credit).
  def deposit_ledger_side
    :debit
  end
end
