# frozen_string_literal: true

class SaleItem < ApplicationRecord
  include VoucherLineItem
  # The list's detailed CSV (VoucherListExport).
  include VoucherLineListColumns
  # The Product Report's per-line share of the bill's discount.
  include BillDiscountShare

  belongs_to :sale, optional: true
  belongs_to :item, optional: true
  belongs_to :product, optional: true
  enum kind: %i[Sale SaleReturn OutWard OutWardReturn ReSaleDeal NewSaleDeal]
  enum purchase_sale_type: %i[Sale_type Return_type]

  after_create :create_item_stock
  after_destroy :destroy_item_stock, unless: :stock_already_released?
  has_paper_trail ignore: [:updated_at]

  scope :purchase_sale_types_sale_only, -> { where(purchase_sale_type: 'Sale_type') }
  scope :purchase_sale_types_return_only, -> { where(purchase_sale_type: 'Return_type') }

  # Sale-side stock movements:
  #   Sale / OutWard => remove stock at recorded cost.
  #   SaleReturn / OutWardReturn / Return_type => return stock.
  def create_item_stock
    # Guard against orphaned references: a return copies historical line items,
    # whose product/item may have been deleted since the original voucher.
    if item_id? && item
      already_stock = item.stock.presence || 0
      if purchase_sale_type == 'Return_type' || kind.to_s == 'SaleReturn'
        item.update(stock: already_stock + quantity.to_f)
      else
        item.update(stock: already_stock - quantity.to_f)
      end
    end

    if product_id? && product
      self.cost_price = product.cost.to_f
      self.total_cost_price = product.cost.to_f * quantity.to_f
      save!
      already_stock = product.stock.presence || 0
      sizes_before = sizes_snapshot(product)

      if purchase_sale_type == 'Return_type' || kind.to_s == 'SaleReturn'
        new_stock = already_stock + quantity.to_f
      else
        new_stock = already_stock - quantity.to_f
      end
      sizes_after = sizes_after_sale(sizes_before)
      product.update(stock: new_stock, **sizes_after)
    end
  end

  def destroy_item_stock
    if item_id? && item
      already_stock = item.stock.presence || 0
      total_stock = purchase_sale_type == 'Return_type' ? already_stock - quantity.to_f : already_stock + quantity.to_f
      item.update(stock: total_stock)
    end

    if product_id? && product
      already_stock = product.stock.presence || 0
      total_stock = purchase_sale_type == 'Return_type' ? already_stock - quantity.to_f : already_stock + quantity.to_f
      remaining_quantity_after = (already_stock.to_f + quantity.to_f)
      cost_total = ((already_stock.to_f * product&.cost.to_f) + (quantity.to_f * cost_price.to_f))
      cost_per_unit = remaining_quantity_after > 0 ? cost_total / remaining_quantity_after : product&.cost.to_f
      product.update(stock: total_stock, cost: cost_per_unit.to_f)
    end
  end

  private

  def sizes_snapshot(record)
    (2..13).each_with_object({}) do |i, h|
      h["size_#{i}"] = record.public_send("size_#{i}").presence&.to_i || 0
    end
  end

  def sizes_after_sale(sizes_before)
    (2..13).each_with_object({}) do |i, h|
      h["size_#{i}".to_sym] = sizes_before["size_#{i}"] - public_send("size_#{i}").to_i
    end
  end
end
