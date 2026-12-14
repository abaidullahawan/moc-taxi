# frozen_string_literal: true

# A line of a purchase order (split out of order_items; see PurchaseOrder).
class PurchaseOrderItem < ApplicationRecord
  belongs_to :purchase_order, optional: true
  include OrderLine

  # The order screens and their templates call a line's header `order`, and its
  # foreign key order_id (the line partials carry it as a hidden field).
  alias_attribute :order_id, :purchase_order_id
  def order = purchase_order
end
