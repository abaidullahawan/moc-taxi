class OrderOutwardItem < ApplicationRecord
  belongs_to :order_outward, optional: true, inverse_of: :order_outward_items
  belongs_to :item, optional: true
  belongs_to :product, optional: true

  enum status: %i[booked open secure only_booked]

  has_paper_trail ignore: [:updated_at]

  def title
    product&.title || item&.title
  end

  # Stock still available for this line's lot, so the form can stop an outward
  # from exceeding what is held. Was OutwardsHelper#remaining_outward_stock.
  def available_stock
    return 0.0 if order_outward.blank? || product_id.blank?

    ColdStorageBalance.remaining_for(
      sys_user_id: order_outward.sys_user_id, product_id: product_id,
      marka: marka, challan_no: challan_no
    )
  end
end
