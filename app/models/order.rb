# The legacy order table, kept read-only after OrderSplit::Backfill copied its
# rows into SaleOrder / PurchaseOrder (same ids). The order screens use those;
# this stays for the backfill, its checks and history. The behaviour is shared
# with them through OrderHeader.
class Order < ApplicationRecord
  # acts_as_paranoid
  enum transaction_type: %i[Purchase Sale Inward Outward]

  has_many :order_items, dependent: :destroy
  has_many :property_plans, dependent: :destroy
  has_one :ledger_book, dependent: :destroy
  has_many :purchase_sale_details, dependent: :destroy
  has_many :purchases, dependent: :destroy
  has_many :sales, dependent: :destroy

  include OrderHeader

  # Before the split a delivery could be a legacy voucher or a split one, on
  # either side.
  def self.delivery_models
    [PurchaseSaleDetail, *present_delivery_models([Sale, Purchase])]
  end
end
