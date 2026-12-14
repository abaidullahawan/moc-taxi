# frozen_string_literal: true

# A purchase order: what has been ordered from a supplier and paid in advance,
# received later against purchases. Split out of the legacy `orders` table
# together with SaleOrder; see there.
class PurchaseOrder < ApplicationRecord
  # Archived and purged as a sale order is; see there.
  acts_as_paranoid

  enum transaction_type: { Purchase: 0, Inward: 2 }

  has_many :order_items, class_name: 'PurchaseOrderItem', dependent: :destroy
  has_many :property_plans, dependent: :destroy
  has_one :ledger_book, dependent: :destroy
  # Never deleted with the order; see SaleOrder.
  has_many :purchases, foreign_key: :order_id, inverse_of: :order

  include OrderHeader
  include VoucherCode

  # Purchases and purchase returns name a purchase order in their order_id.
  def self.delivery_models
    present_delivery_models([Purchase, PurchaseReturn])
  end
end
