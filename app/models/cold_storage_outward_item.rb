# One lot released on a storage issue. Named columns replacing the size_N
# grab bag:
#
#   size_13 marka   size_10 challan_no  size_9 stock_qty
#   size_8  room_no size_7  rack_no     size_6 remaining_qty
#   size_5  billing_days    size_4 total_qty
#
# Note size_4 meant billing_months on an inward row and total_qty here -- the
# split into two tables is what lets both have an honest name.
class ColdStorageOutwardItem < ApplicationRecord
  include ColdStorageBalance::Sync

  belongs_to :cold_storage_outward, optional: true, inverse_of: :cold_storage_outward_items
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

  # The receipt this release draws down.
  def inward_item
    ColdStorageInwardItem.find_by(product_id: product_id, marka: marka, challan_no: challan_no)
  end

  private

  # Required by ColdStorageBalance::Sync.
  def cold_storage_document
    cold_storage_outward
  end
end
