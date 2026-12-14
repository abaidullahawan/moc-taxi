# frozen_string_literal: true

class PurchaseItem < ApplicationRecord
  include VoucherLineItem
  # The list's detailed CSV (VoucherListExport).
  include VoucherLineListColumns

  belongs_to :purchase, optional: true
  belongs_to :item, optional: true
  belongs_to :product, optional: true
  enum kind: %i[Purchase PurchaseReturn InWard InwardReturn]
  enum purchase_sale_type: %i[Sale_type Return_type]

  after_create :create_item_stock
  after_destroy :destroy_item_stock, unless: :stock_already_released?
  has_paper_trail ignore: [:updated_at]

  scope :purchase_sale_types_sale_only, -> { where(purchase_sale_type: 'Sale_type') }
  scope :purchase_sale_types_return_only, -> { where(purchase_sale_type: 'Return_type') }

  # Set only on the copy #restock_for_edit builds from #stock_snapshot: the unit
  # cost the line went in at, which that copy (it has no voucher) cannot work out.
  # A plain accessor, not an attribute, so it stays out of PaperTrail versions.
  attr_accessor :snapshot_net_cost

  def stock_snapshot
    super.merge('snapshot_net_cost' => net_cost_price)
  end

  # What a unit actually cost: cost_price less this line's share of the
  # voucher's discount. The weighted product / item cost is built from this —
  # from cost_price alone, 100 @ 20 with 400 off went into stock at 2,000, not
  # the 1,600 payable.
  #
  # +before_save+ reads the voucher as it was before the save in progress, so
  # a line an edit removes comes out at the cost it went in at even when the
  # same edit changed the discount.
  def net_cost_price(before_save: false)
    return snapshot_net_cost unless snapshot_net_cost.nil?

    cost_price.to_f * (1 - voucher_discount_ratio(before_save: before_save))
  end

  # Purchase-side stock movements:
  #   Purchase / InWard => add stock at weighted-avg cost.
  #   PurchaseReturn / InwardReturn / Return_type => remove stock.
  def create_item_stock
    if item_id? && item
      already_stock = item.stock.presence || 0
      if purchase_sale_type == 'Return_type'
        item.update(stock: already_stock - quantity.to_f)
      else
        update(remaining_quantity: quantity)
        cost_avg = ((item.cost.to_f * [already_stock, 0].max.to_f) +
                    (net_cost_price * quantity.to_f)) /
                   ([already_stock, 0].max + quantity.to_f)
        item.update(stock: already_stock + quantity.to_f, cost: cost_avg, sale: sale_price)
      end
    end

    if product_id? && product
      already_stock = product.stock.presence || 0
      sizes_before = sizes_snapshot(product)
      if purchase_sale_type == 'Return_type'
        new_stock = already_stock - quantity.to_f
      else
        new_stock = already_stock + quantity.to_f
      end
      sizes_after = sizes_after_purchase(sizes_before)

      cost_avg = (((product.cost.to_f * [already_stock, 0].max.to_f) +
                   (net_cost_price * quantity.to_f)) /
                  ([already_stock, 0].max + quantity.to_f)).round(5)
      product.update(stock: new_stock, cost: cost_avg, sale: sale_price, **sizes_after)
    end
  end

  def destroy_item_stock
    # Same as the product branch below. This one had the stock sign inverted
    # (removing a purchased line ADDED its quantity again) and re-averaged the
    # item's cost from the product's cost, which is nil for an item line.
    if item_id? && item
      already_stock = item.stock.presence || 0
      total_stock = purchase_sale_type == 'Return_type' ? already_stock + quantity.to_f : already_stock - quantity.to_f
      remaining_quantity_after = (already_stock.to_f - quantity.to_f)
      cost_total = ((already_stock.to_f * item.cost.to_f) - (quantity.to_f * net_cost_price(before_save: true)))
      cost_per_unit = remaining_quantity_after > 0 ? cost_total / remaining_quantity_after : item.cost.to_f
      item.update(stock: total_stock, cost: cost_per_unit.to_f, sale: sale_price.to_f)
    end

    if product_id? && product
      already_stock = product.stock.presence || 0
      total_stock = purchase_sale_type == 'Return_type' ? already_stock + quantity.to_f : already_stock - quantity.to_f
      remaining_quantity_after = (already_stock.to_f - quantity.to_f)
      cost_total = ((already_stock.to_f * product&.cost.to_f) - (quantity.to_f * net_cost_price(before_save: true)))
      cost_per_unit = remaining_quantity_after > 0 ? cost_total / remaining_quantity_after : product&.cost.to_f
      product.update(stock: total_stock, cost: cost_per_unit.to_f, sale: sale_price.to_f)
    end
  end

  private

  # A purchase line also sets the weighted cost and the sale price.
  def stock_attributes
    super + %w[cost_price sale_price]
  end

  # A discount change on the voucher re-costs a line the edit left as it was.
  def restock_needed?(before)
    super || (before['snapshot_net_cost'].to_f - net_cost_price).abs > 1e-9
  end

  # The share of the goods the voucher's discount takes off, 0..1: discount
  # over the bill less carriage and loading (not stock). Header figures only,
  # so a line's share does not shift while its sibling lines are saved,
  # archived or restored one by one.
  def voucher_discount_ratio(before_save: false)
    voucher = purchase
    return 0.0 unless voucher

    read = lambda do |attr|
      if before_save && voucher.saved_change_to_attribute?(attr)
        voucher.attribute_before_last_save(attr)
      else
        voucher[attr]
      end
    end
    goods = read.call(:total_bill).to_f - read.call(:carriage).to_f - read.call(:loading).to_f
    return 0.0 unless goods.positive?

    (read.call(:discount_price).to_f / goods).clamp(0.0, 1.0)
  end

  def sizes_snapshot(record)
    (2..13).each_with_object({}) do |i, h|
      h["size_#{i}"] = record.public_send("size_#{i}").presence&.to_i || 0
    end
  end

  def sizes_after_purchase(sizes_before)
    (2..13).each_with_object({}) do |i, h|
      h["size_#{i}".to_sym] = sizes_before["size_#{i}"] + public_send("size_#{i}").to_i
    end
  end
end
