# frozen_string_literal: true

# A line of a sale order (split out of order_items; see SaleOrder).
class SaleOrderItem < ApplicationRecord
  belongs_to :sale_order, optional: true
  include OrderLine

  # The order screens and their templates call a line's header `order`, and its
  # foreign key order_id (the line partials carry it as a hidden field).
  alias_attribute :order_id, :sale_order_id
  def order = sale_order
end
