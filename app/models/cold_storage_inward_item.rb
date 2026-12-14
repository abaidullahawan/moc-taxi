# One lot on a storage receipt: a marka/challan of a product placed in a room
# and rack. The generic size_N columns it used to live in are now named:
#
#   size_13 marka   size_12 builty_no  size_11 vehicle_no  size_10 challan_no
#   size_9  stock_qty  size_8 room_no  size_7  rack_no
#   size_5  billing_days  size_4 billing_months  size_2 total_mazdoori
class ColdStorageInwardItem < ApplicationRecord
  include ColdStorageBalance::Sync

  belongs_to :cold_storage_inward, optional: true, inverse_of: :cold_storage_inward_items
  belongs_to :item, optional: true
  belongs_to :product, optional: true

  enum status: %i[booked open secure only_booked]

  has_paper_trail ignore: [:updated_at]

  def title
    product&.title || item&.title
  end

  def lot_key
    ColdStorageBalance.key(product_id, marka, challan_no)
  end

  # Outward rows recorded against this receipt's lot.
  def outward_items
    return ColdStorageOutwardItem.none if cold_storage_inward.blank?

    ColdStorageOutwardItem
      .joins(:cold_storage_outward)
      .where(cold_storage_outwards: { sys_user_id: cold_storage_inward.sys_user_id },
             product_id: product_id, marka: marka, challan_no: challan_no)
  end

  private

  # Required by ColdStorageBalance::Sync.
  def cold_storage_document
    cold_storage_inward
  end
end
