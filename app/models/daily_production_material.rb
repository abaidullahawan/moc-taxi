# One raw material of a DailyProduction: the formula's estimate for the units
# produced (fixed) beside what was actually used, both at the formula's rate.
# DailyProduction computes every figure here; the stock moves through the run's
# Production voucher (DailyProduction#sync_settlement!).
class DailyProductionMaterial < ApplicationRecord
  belongs_to :daily_production, inverse_of: :daily_production_materials
  belongs_to :material, optional: true # the formula row it was copied from
  belongs_to :item, optional: true
  belongs_to :product, optional: true

  has_paper_trail ignore: [:updated_at]

  def title
    return stockable.title.presence || 'Untitled material' if stockable

    # Deleted since: still named, as the stock log names it.
    gone = item_id.present? ? Item.with_deleted.find_by(id: item_id) : Product.with_deleted.find_by(id: product_id)
    gone ? "#{gone.title} (deleted)" : 'Unknown material'
  end

  # The product or raw item whose stock this row draws on (nil once deleted).
  def stockable
    item_id.present? ? item : product
  end

  # ['Item', id] / ['Product', id]: how DailyProduction nets stock per material.
  def stock_key
    if item_id.present? then ['Item', item_id]
    elsif product_id.present? then ['Product', product_id]
    end
  end

  def kind
    item_id.present? ? 'Item' : 'Product'
  end

  def variance_quantity
    actual_quantity.to_d - estimated_quantity.to_d
  end

  def variance_cost
    actual_cost.to_d - estimated_cost.to_d
  end
end
