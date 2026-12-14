# frozen_string_literal: true

# A damaged line on a Damage / Settlement voucher.
#
# Stock is handled apart from a normal return, which is the point of the
# screen:
#   * customer side — the goods come back damaged and are written off, so they
#     do NOT re-enter sellable stock (a sale return would add them back);
#   * supplier side — damaged goods we hold leave sellable stock, as a purchase
#     return's do.
# The line keeps the product, quantity and cost either way, which is what a
# damage report reads.
#
# On a Production voucher (DailyProduction) the raw materials used are
# Sale_type lines and leave stock as damage does; the product made is a
# Return_type line and comes INTO stock.
class SettlementItem < ApplicationRecord
  include VoucherLineItem
  # The list's detailed CSV (VoucherListExport). The lines make up the value
  # settled, as a return's do, so none is negative; the type is the kind.
  include VoucherLineListColumns

  belongs_to :settlement, optional: true
  belongs_to :item, optional: true
  belongs_to :product, optional: true
  enum kind: { Damage: 0, Settlement: 1, Production: 2 }, _prefix: :kind
  enum purchase_sale_type: %i[Sale_type Return_type]

  before_create :stamp_cost
  after_create :create_item_stock
  after_destroy :destroy_item_stock, unless: :stock_already_released?
  has_paper_trail ignore: [:updated_at]

  def create_item_stock
    return unless takes_stock?

    move_stock(-stock_sign * quantity.to_f)
  end

  def destroy_item_stock
    return unless takes_stock?

    move_stock(stock_sign * quantity.to_f)
  end

  # The product a production made, as against a material it used.
  def produced?
    Return_type? && settlement&.kind_Production?
  end

  # A material a production used.
  def used_in_production?
    !Return_type? && settlement&.kind_Production?
  end

  # The detailed CSV's Type (VoucherLineListColumns): Damage, Settlement, or
  # on a production the material used and the product Made.
  def list_type
    produced? ? 'Made' : settlement&.kind.to_s
  end

  private

  def list_sale_side?
    settlement&.sale?
  end

  def list_on_return?
    true
  end

  def takes_stock?
    settlement&.purchase?
  end

  # +1 for a line that takes stock out when created, -1 for one that puts it in.
  def stock_sign
    produced? ? -1 : 1
  end

  def move_stock(change)
    item.update(stock: (item.stock.presence || 0) + change) if item_id? && item
    product.update(stock: (product.stock.presence || 0) + change) if product_id? && product
  end

  # What the damage cost us, when the form did not post it (the customer-side
  # row prices at the sale rate and carries cost hidden).
  def stamp_cost
    source = product || item
    self.cost_price = source.cost.to_f if cost_price.blank? && source
    self.total_cost_price = cost_price.to_f * quantity.to_f if total_cost_price.blank?
  end

  # The direction lives on the voucher, so the before-edit copy that
  # restock_for_edit reverses needs the voucher id to know it.
  def stock_attributes
    super + %w[settlement_id]
  end
end
