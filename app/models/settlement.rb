# frozen_string_literal: true

# Damage / Settlement voucher — Sales → Damage / Settlement and Purchase →
# Damage / Settlement (one table, `direction` says which).
#
#   kind Damage      damaged goods on the lines, and the value settled for them
#   kind Settlement  an amount settled against an invoice (sale_id / purchase_id),
#                    lines optional
#   kind Production  a daily production's voucher (DailyProduction#sync_settlement!),
#                    supplier side, no party and no money: its lines take the
#                    raw materials used out of stock and put the quantity made
#                    into the product's. Made and changed only by its daily
#                    production -- the Damage / Settlement screens show it but
#                    neither edit nor delete it.
#
# Money is posted the way a return posts it:
#   total_bill  the value settled — credited to the customer (sale side) or
#               credited to us by the supplier (purchase side)
#   amount      the part of it paid in cash now through the account: refunded
#               to the customer (out) / paid back by the supplier (in)
# so the customer ledger ends up exactly as a SaleReturn / PurchaseReturn of the
# same figures would leave it. Stock: see SettlementItem.
class Settlement < ApplicationRecord
  include VoucherHeader
  include VoucherChartData
  include VoucherCode
  # The list's CSV columns (VoucherListExport).
  include VoucherListColumns

  enum direction: { sale: 0, purchase: 1 }

  # order_id names a sale order on a sale-side settlement, a purchase order on a
  # purchase-side one.
  belongs_to :sale_order, foreign_key: :order_id, optional: true
  belongs_to :purchase_order, foreign_key: :order_id, optional: true

  def order
    sale? ? sale_order : purchase_order
  end

  # One table, a prefix per side. A Production voucher belongs to its daily
  # production, which numbers it, so it takes no code.
  def voucher_code_document
    "#{direction}_settlement" unless kind_Production?
  end
  enum kind: { Damage: 0, Settlement: 1, Production: 2 }, _prefix: :kind

  # What the Damage / Settlement form offers; Production comes from Daily
  # Production only.
  MANUAL_KINDS = %w[Damage Settlement].freeze

  has_one :daily_production, inverse_of: :settlement

  # Set by DailyProduction while it rebuilds or removes its own voucher.
  attr_accessor :changed_by_daily_production

  before_destroy :keep_production_voucher, prepend: true

  # The invoice being settled against, when there is one.
  belongs_to :sale, optional: true
  belongs_to :purchase, optional: true

  has_many :settlement_items, dependent: :destroy
  accepts_nested_attributes_for :settlement_items,
                                reject_if: :check_rejectable?,
                                allow_destroy: true

  alias_method :line_items, :settlement_items

  # Serials go the way the stock does (SettlementItem): the customer side takes
  # back serials that were sold to them, as a sale return does (written off, so
  # not back in stock); the supplier side sends back serials in stock, as a
  # purchase return does. One serial per unit of a product tracked by serial.
  include VoucherSerials

  def serial_check_side
    "#{direction}_settlement"
  end

  def serial_refused
    sale? ? 'Serial not sold, or already returned' : 'Serial not in stock'
  end

  # Customer side: the settled value is credited to them (bill on credit), as a
  # sale return does. Supplier side: they credit us (bill on debit), as a
  # purchase return does. See VoucherHeader#ledger_debit_credit.
  def ledger_bill_on_debit?
    purchase?
  end

  # The settled value goes to the Sale account on the customer side, to
  # Purchase on the supplier side (VoucherHeader#sync_bill_payment!).
  def bill_account_id
    sale? ? Account::SALE_ID : Account::PURCHASE_ID
  end

  # Cash refunded to a customer leaves the account; cash a supplier pays back
  # comes in.
  def cash_side
    sale? ? :debit : :credit
  end

  # VoucherHeader's versions pick the payment side from the Sale / Purchase
  # kind names, which a Damage / Settlement kind is neither of.
  def modify_account_balance
    return unless books_cash_payment?

    payments.create(account_id: account_id, cash_side => amount.to_f,
                    comment: "Damage/Settlement Voucher #{code_or_number} || #{created_at.strftime('%d/%b/%y at %I:%M%p')}")
  end

  def update_account_balance
    sync_cash_payment("Edit Damage/Settlement Voucher #{code_or_number}  ||  #{updated_at.strftime('%d/%b/%y at %I:%M%p')}")
    sync_ledger_book
  end

  # "Add payment": cash that changes hands for the settlement after it was
  # saved, tagged ledger_books.settlement_deposit_id = settlement id
  # (LedgerBook#deposit_settlement). See VoucherDeposits; included after
  # VoucherChartData, whose Paid card it adds to.
  include VoucherDeposits
  deposits_tagged_by :settlement_deposit_id, inverse_of: :deposit_settlement

  # Damaged goods are held as a return of the same direction is: no more than
  # the party was sold (bought from them) less what came back already, against
  # the invoice when made from one, and on the supplier side no more than is
  # in stock. See VoucherReturnLimit / ReturnLimit (direction picks the side).
  include VoucherReturnLimit

  # The side the settlement's own cash takes (VoucherHeader#ledger_debit_credit):
  # refunded to a customer debits them (money out); a supplier paying back is
  # credited to them (money in).
  def deposit_ledger_side
    sale? ? :debit : :credit
  end

  private

  # A production voucher goes with its daily production, never on its own
  # (archiving it would put the materials back while the run still says they
  # were used). Covers the list's bulk delete too.
  def keep_production_voucher
    return unless kind_Production? && !changed_by_daily_production

    errors.add(:base, 'A production voucher is changed from its Daily Production')
    throw :abort
  end
end
