# frozen_string_literal: true

# What every order line shares: SaleOrderItem and PurchaseOrderItem, and the
# legacy OrderItem they were copied from (OrderSplit::Backfill). The including
# model declares its own belongs_to for its header.
module OrderLine
  extend ActiveSupport::Concern
  # Amounts and quantities are DECIMAL in MySQL, Float in Ruby.
  include FloatAmounts

  included do
    # Reports read only the user's history (HistoryReadScope, by the order's
    # date).
    include HistoryReadScope
    belongs_to :item, optional: true
    belongs_to :product, optional: true
    enum transaction_type: %i[Purchase Sale Inward Outward]
    enum purchase_sale_type: %i[Sale_type Return_type Inward_type Outward_type]
    enum status: %i[booked open secure only_booked]
    has_paper_trail ignore: [:updated_at]
  end
end
