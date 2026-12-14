class OrderInwardItem < ApplicationRecord
  belongs_to :order_inward, optional: true, inverse_of: :order_inward_items
  belongs_to :item, optional: true
  belongs_to :product, optional: true

  enum status: %i[booked open secure only_booked]

  has_paper_trail ignore: [:updated_at]

  def title
    product&.title || item&.title
  end
end
