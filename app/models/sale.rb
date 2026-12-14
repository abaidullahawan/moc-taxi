# frozen_string_literal: true

class Sale < ApplicationRecord
  include VoucherHeader
  include VoucherChartData
  include VoucherCode

  enum kind: %i[Sale SaleReturn OutWard OutWardReturn ReSaleDeal NewSaleDeal]

  belongs_to :order, class_name: 'SaleOrder', optional: true, inverse_of: :sales

  has_many :sale_items, dependent: :destroy
  accepts_nested_attributes_for :sale_items,
                                reject_if: :check_rejectable?,
                                allow_destroy: true

  alias_method :line_items, :sale_items

  # The customer owes the bill (debit) and is credited with what they pay. A
  # party in the Supplier group is the other way round: the sale is set
  # against what we owe them. See VoucherHeader#ledger_debit_credit.
  def ledger_bill_on_debit?
    sys_user&.user_group != 'Supplier' && !kind.to_s.include?('Return')
  end

  # Serials a sale takes: one per unit of a product tracked by serial number,
  # so a sale whose serial row was removed is refused; entered once, not
  # already sold, and of the line's product -- one bought or in stock under
  # another product is refused, naming that product (SerialStock#sold). See
  # VoucherSerials.
  include VoucherSerials
  serials_checked_as 'sale', refused: 'Serial already sold'

  # Keeps at least what its sale returns took back, and is not archived while
  # one is live. See VoucherReturnFloor.
  include VoucherReturnFloor

  # One line per product; more of it is that line's quantity.
  include VoucherSingleLinePerProduct

  # The sale deals screens (SaleDealsController) filter on the legacy
  # purchase_sale_details.transaction_type numbers, 8 = ReSaleDeal and
  # 9 = NewSaleDeal, in their links and filter form; this keeps q[transaction_type_eq]
  # meaning the same thing on Sale's kind.
  LEGACY_DEAL_TYPES = { 8 => 'ReSaleDeal', 9 => 'NewSaleDeal' }.freeze
  ransacker :transaction_type, type: :integer, formatter: ->(value) { kinds[LEGACY_DEAL_TYPES[value.to_i]] } do
    arel_table[:kind]
  end

  # "Add Deposit": further payments towards a sale, made after it was saved.
  # Each is a party ledger row tagged ledger_books.sale_deposit_id = sale id
  # (LedgerBook#deposit_sale), not part of the Sale row's own amount. See
  # VoucherDeposits; included after VoucherChartData, whose Paid card it adds to.
  include VoucherDeposits
  deposits_tagged_by :sale_deposit_id, inverse_of: :deposit_sale

  # The list's CSV columns (VoucherListExport).
  include VoucherListColumns

  # Which side of the party's ledger a deposit lands on: the side the invoice's
  # own paid amount uses (VoucherPersistence#build_customer_ledger_book) — a
  # customer paying is a credit, a party in the Supplier group a debit.
  def deposit_ledger_side
    sys_user&.user_group == 'Supplier' ? :debit : :credit
  end
end
