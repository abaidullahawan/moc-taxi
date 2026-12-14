# frozen_string_literal: true

# Line item for a PurchaseReturn.  Mirrors PurchaseItem; a purchase return
# always REMOVES stock (the Return_type branch of the original PurchaseItem
# logic), so the stock callbacks below are the return-only variant.
class PurchaseReturnItem < ApplicationRecord
  include VoucherLineItem
  # The list's detailed CSV (VoucherListExport).
  include VoucherLineListColumns

  belongs_to :purchase_return, optional: true
  belongs_to :item, optional: true
  belongs_to :product, optional: true
  enum kind: { PurchaseReturn: 1, InwardReturn: 3 }
  enum purchase_sale_type: %i[Sale_type Return_type]

  after_create :create_item_stock
  after_destroy :destroy_item_stock, unless: :stock_already_released?
  has_paper_trail ignore: [:updated_at]

  # A purchase return removes the returned stock from inventory.
  def create_item_stock
    if item_id? && item
      item.update(stock: (item.stock.presence || 0) - quantity.to_f)
    end

    if product_id? && product
      sizes_after = sizes_after_return(sizes_snapshot(product))
      product.update(stock: (product.stock.presence || 0) - quantity.to_f, **sizes_after)
    end
  end

  def destroy_item_stock
    if item_id? && item
      item.update(stock: (item.stock.presence || 0) + quantity.to_f)
    end

    if product_id? && product
      product.update(stock: (product.stock.presence || 0) + quantity.to_f)
    end
  end

  private

  def sizes_snapshot(record)
    (2..13).each_with_object({}) do |i, h|
      h["size_#{i}"] = record.public_send("size_#{i}").presence&.to_i || 0
    end
  end

  # Returning purchased stock removes those sizes again.
  def sizes_after_return(sizes_before)
    (2..13).each_with_object({}) do |i, h|
      h["size_#{i}".to_sym] = sizes_before["size_#{i}"] - public_send("size_#{i}").to_i
    end
  end
end
