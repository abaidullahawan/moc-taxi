# frozen_string_literal: true

# Line item for a SaleReturn.  Mirrors SaleItem; a return always ADDS stock
# back (the Return_type / SaleReturn branch of the original SaleItem logic),
# so the stock callbacks below are the return-only variant.
class SaleReturnItem < ApplicationRecord
  include VoucherLineItem
  # The list's detailed CSV (VoucherListExport).
  include VoucherLineListColumns
  # The Product Report's per-line share of the bill's discount.
  include BillDiscountShare

  belongs_to :sale_return, optional: true
  belongs_to :item, optional: true
  belongs_to :product, optional: true
  enum kind: { SaleReturn: 1, OutWardReturn: 3 }
  enum purchase_sale_type: %i[Sale_type Return_type]

  after_create :create_item_stock
  after_destroy :destroy_item_stock, unless: :stock_already_released?
  has_paper_trail ignore: [:updated_at]

  # A sale return returns stock to inventory.
  def create_item_stock
    if item_id? && item
      item.update(stock: (item.stock.presence || 0) + quantity.to_f)
    end

    if product_id? && product
      self.cost_price       = product.cost.to_f
      self.total_cost_price = product.cost.to_f * quantity.to_f
      save!
      already_stock = product.stock.presence || 0
      sizes_after   = sizes_after_return(sizes_snapshot(product))
      product.update(stock: already_stock + quantity.to_f, **sizes_after)
    end
  end

  def destroy_item_stock
    if item_id? && item
      item.update(stock: (item.stock.presence || 0) - quantity.to_f)
    end

    if product_id? && product
      product.update(stock: (product.stock.presence || 0) - quantity.to_f)
    end
  end

  private

  def sizes_snapshot(record)
    (2..13).each_with_object({}) do |i, h|
      h["size_#{i}"] = record.public_send("size_#{i}").presence&.to_i || 0
    end
  end

  # Returning stock adds the returned sizes back.
  def sizes_after_return(sizes_before)
    (2..13).each_with_object({}) do |i, h|
      h["size_#{i}".to_sym] = sizes_before["size_#{i}"] + public_send("size_#{i}").to_i
    end
  end
end
