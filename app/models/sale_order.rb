# frozen_string_literal: true

# A sale order (a booking, on a housing scheme): what a customer has ordered
# and paid in advance, delivered later against sales invoices. Split out of the
# legacy `orders` table together with PurchaseOrder; the columns, the flow and
# the screens are the ones Order had (OrderHeader). Copied rows keep their
# legacy id, so legacy_order_id equals id on them.
class SaleOrder < ApplicationRecord
  # The list's Delete archives (OrderHeader#archive!), Delete permanently on
  # Archived purges (OrderHeader#purge!).
  acts_as_paranoid

  enum transaction_type: { Sale: 1, Outward: 3 }

  has_many :order_items, class_name: 'SaleOrderItem', dependent: :destroy
  has_many :property_plans, dependent: :destroy
  has_one :ledger_book, dependent: :destroy
  # Never deleted with the order: one that has any is not archived, and purge!
  # only unlinks the archived ones.
  has_many :sales, foreign_key: :order_id, inverse_of: :order

  include OrderHeader
  include VoucherCode

  # Sales invoices and sale returns name a sale order in their order_id.
  def self.delivery_models
    present_delivery_models([Sale, SaleReturn])
  end
end
