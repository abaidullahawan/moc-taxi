# A line of a legacy order; see Order.
class OrderItem < ApplicationRecord
  belongs_to :order, optional: true
  include OrderLine
end
