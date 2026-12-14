class PurchaseSaleItem < ApplicationRecord
  # Amounts and quantities are DECIMAL in MySQL, Float in Ruby.
  include FloatAmounts
  belongs_to :purchase_sale_detail, optional: true
  belongs_to :item, optional: true
  belongs_to :product, optional: true
  enum transaction_type: %i[Purchase Sale SaleReturn PurchaseReturn]
  enum purchase_sale_type: %i[Sale_type Return_type]

  COLD_STORAGE_TYPES = %w[InWard OutWard].freeze

  # A line item's transaction_type must always agree with its invoice's.
  #
  # It was only ever set by a `f.hidden_field :transaction_type` inside each
  # legacy line-item partial (see purchase_sale_details/_purchase_sale_items_
  # fields_new*.html.erb). The v2 forms that replaced them — v2/*/sales_invoices,
  # purchases, sale_returns, purchase_returns — do not render that field, and
  # nothing else supplied it, so every item written through them landed with
  # transaction_type NULL while its parent detail was typed correctly.
  #
  # The effect is invisible on the invoice screens and total on the reports:
  # they filter `where(transaction_type: "Sale")`, which matches no NULL row, so
  # Product Report, Sale Report and the stock statement silently omitted them.
  # In this database it began 2026-08-04 and left 1,034 of 2,146 rows NULL —
  # every row since — after twelve clean months.
  #
  # Deriving it from the parent rather than re-adding four hidden fields: the
  # value is not the form's to decide, it is a fact about the invoice the item
  # belongs to. A hidden field can also be edited by the client; this cannot.
  #
  # Only fills a BLANK value — an explicitly-set type (a return line on a sale
  # invoice, which is a real case: purchase_sale_type distinguishes them) is
  # left exactly as given.
  before_validation :inherit_transaction_type_from_detail

  # The stock log (ProductStockLog) names the voucher behind every movement a
  # line makes; prepended so it wraps the stock methods below.
  module StockAttribution
    def create_item_stock
      ProductStockLog.attributing(purchase_sale_detail) { super }
    end

    def destroy_item_stock
      ProductStockLog.attributing(purchase_sale_detail) { super }
    end
  end
  prepend StockAttribution

  after_create :create_item_stock
  after_destroy :destroy_item_stock
  # after_update :update_item_stock
  after_save :sync_cold_storage_balance_qty
  after_destroy :sync_cold_storage_balance_qty
  has_paper_trail ignore: [:updated_at]


  scope :purchase_sale_types_sale_only, -> { where(purchase_sale_type: "Sale_type")}
  scope :purchase_sale_types_return_only, -> { where(purchase_sale_type: "Return_type")}

  # Canonical grouping key for a cold-storage lot.
  # MySQL compares size_13/size_10 under utf8mb4_unicode_ci, which ignores case
  # and trailing spaces, so "PLASTIC KPS" and "plastic kps " are the same marka
  # to every WHERE clause in this flow. Ruby Hash lookups are exact, so any
  # receipt-count hash keyed off raw column values must be normalised the same
  # way — otherwise a row whose casing differs misses the hash, reads back a
  # count of 0 and wrongly takes the single-receipt branch in #outwards_for_inward,
  # showing another receipt's outwards as its own.
  def self.cold_storage_key(product_id, size_13, size_10)
    [product_id, size_13.to_s.strip.downcase, size_10.to_s.strip.downcase]
  end

  # Attribute OutWard rows to a single InWard receipt.
  # `outward_scope` must already be filtered to the same cold-storage key
  # (customer, product, marka/size_13, challan/size_10). When only one inward
  # receipt exists for that key, every matching outward belongs to it (legacy
  # behaviour, independent of inward_date). When several receipts share the same
  # marka+challan, an outward is attributed to the receipt whose in-date matches
  # the outward's recorded inward_date, so each receipt shows only its own
  # outwards instead of the whole shared list.
  def self.outwards_for_inward(inward, outward_scope, receipt_count)
    return outward_scope if receipt_count.to_i <= 1

    in_date = inward.purchase_sale_detail&.created_at&.to_date
    outward_scope.where('DATE(purchase_sale_items.inward_date) = ?', in_date)
  end

  # Recompute and store balance_qty for every inward row of a cold-storage key
  # (customer/sys_user_id, product, marka/size_13, challan/size_10).
  # Mirrors the display formula: inward.quantity - matching outward size_9.
  # Outwards are attributed per receipt via #outwards_for_inward so that two
  # inward receipts sharing the same marka+challan don't each subtract the full
  # outward total (which produced negative balances).
  def self.recompute_cold_storage_balance(sys_user_id:, product_id:, size_13:, size_10:)
    scope = ->(type) {
      joins(:purchase_sale_detail).where(
        purchase_sale_details: { transaction_type: type, sys_user_id: sys_user_id },
        product_id: product_id, size_13: size_13, size_10: size_10
      )
    }
    outward = scope.call('OutWard')
    inwards = scope.call('InWard').includes(:purchase_sale_detail).to_a
    receipt_count = inwards.size
    inwards.each do |inw|
      out_sum = outwards_for_inward(inw, outward, receipt_count).sum(:size_9).to_f
      # update_column skips callbacks (no recursion) and validations/timestamps
      inw.update_column(:balance_qty, inw.quantity.to_f - out_sum)
    end
  end
  # See the before_validation above. Reads the parent's type and copies it when
  # this row has none.
  #
  # purchase_sale_detail is `optional: true`, so an item can exist without one;
  # in that case there is nothing to inherit and the row is left as it is rather
  # than guessed at.
  def inherit_transaction_type_from_detail
    return if transaction_type.present?

    parent = purchase_sale_detail
    return if parent.nil?

    parent_type = parent.transaction_type
    return if parent_type.blank?

    # Both models declare the same enum, but only the first two members overlap
    # in meaning (Purchase/Sale). Guard so an unexpected parent value raises
    # nothing and simply leaves the item untouched.
    self.transaction_type = parent_type if self.class.transaction_types.key?(parent_type.to_s)
  end

  def create_item_stock
    if self.item_id? and self.transaction_type=="Purchase"
      if self.purchase_sale_type=="Return_type"
        already_stock = item.stock.present? ? item.stock : 0
        total_stock = already_stock-self.quantity.to_f
        item.update(stock: total_stock)
      else
        already_stock = item.stock.present? ? item.stock : 0
        total_stock = already_stock+self.quantity.to_f
        self.update(remaining_quantity: self.quantity)
        cost_price=((item.cost.to_f*([already_stock, 0].max).to_f)+(self.cost_price.to_f*self.quantity.to_f))/([already_stock, 0].max+self.quantity.to_f)
        item.update(stock: total_stock,cost:cost_price,sale:self.sale_price)
      end
    elsif self.item_id?
      if self.purchase_sale_type=="Return_type"
        already_stock = item.stock.present? ? item.stock : 0
        total_stock = already_stock+self.quantity.to_f
        item.update(stock: total_stock)
      else
        already_stock = item.stock.present? ? item.stock : 0
        total_stock = already_stock-self.quantity.to_f
        item.update(stock: total_stock)
      end
    end

    if self.product_id? and self.transaction_type=="Purchase"
      already_stock = product.stock.present? ? product.stock : 0
      s2_stock = product.size_2.present? ? product.size_2.to_i : 0
      s3_stock = product.size_3.present? ? product.size_3.to_i : 0
      s4_stock = product.size_4.present? ? product.size_4.to_i : 0
      s5_stock = product.size_5.present? ? product.size_5.to_i : 0
      s6_stock = product.size_6.present? ? product.size_6.to_i : 0
      s7_stock = product.size_7.present? ? product.size_7.to_i : 0
      s8_stock = product.size_8.present? ? product.size_8.to_i : 0
      s9_stock = product.size_9.present? ? product.size_9.to_i : 0
      s10_stock = product.size_10.present? ? product.size_10.to_i : 0
      s11_stock = product.size_11.present? ? product.size_11.to_i : 0
      s12_stock = product.size_12.present? ? product.size_12.to_i : 0
      s13_stock = product.size_13.present? ? product.size_13.to_i : 0
      if self.purchase_sale_type=="Return_type"
        total_stock = already_stock-self.quantity.to_f
      else
        total_stock = already_stock+self.quantity.to_f
      end
      ts2_stock = s2_stock+self.size_2.to_i
      ts3_stock = s3_stock+self.size_3.to_i
      ts4_stock = s4_stock+self.size_4.to_i
      ts5_stock = s5_stock+self.size_5.to_i
      ts6_stock = s6_stock+self.size_6.to_i
      ts7_stock = s7_stock+self.size_7.to_i
      ts8_stock = s8_stock+self.size_8.to_i
      ts9_stock = s9_stock+self.size_9.to_i
      ts10_stock = s10_stock+self.size_10.to_i
      ts11_stock = s11_stock+self.size_11.to_i
      ts12_stock = s12_stock+self.size_12.to_i
      ts13_stock = s13_stock+self.size_13.to_i

      cost_price=(((product.cost.to_f*([already_stock, 0].max).to_f)+(self.cost_price.to_f*self.quantity.to_f))/([already_stock, 0].max+self.quantity.to_f)).round(5)
      product.update(stock: total_stock,cost:cost_price,sale:self.sale_price,size_2:ts2_stock,size_3:ts3_stock,size_4:ts4_stock,size_5:ts5_stock,size_6:ts6_stock,size_7:ts7_stock,size_8:ts8_stock,size_9:ts9_stock,size_10:ts10_stock,size_11:ts11_stock,size_12:ts12_stock,size_13:ts13_stock)
      PurchaseSaleItem.where(product_id: self.product_id).where(transaction_type: "Sale").where('extra_quantity<0').each do |purchase|
        quantity=purchase.quantity.to_f-purchase.extra_quantity.to_f.abs
        extra_quantity=purchase.extra_quantity.to_f.abs
        price=purchase.cost_price*quantity
        extra_price=cost_price*extra_quantity
        avg_cost=(price+extra_price)/purchase.quantity
        total_cost=avg_cost*(quantity+extra_quantity)
        purchase.update(cost_price: avg_cost,total_cost_price: total_cost,extra_quantity:0)
      end
    elsif self.product_id?
      self.cost_price = product.cost.to_f
      self.total_cost_price = product.cost.to_f*self.quantity.to_f
      self.save!
      already_stock = product.stock.present? ? product.stock : 0
      total_stock = already_stock-self.quantity.to_f
      s2_stock = product.size_2.present? ? product.size_2.to_i : 0
      s3_stock = product.size_3.present? ? product.size_3.to_i : 0
      s4_stock = product.size_4.present? ? product.size_4.to_i : 0
      s5_stock = product.size_5.present? ? product.size_5.to_i : 0
      s6_stock = product.size_6.present? ? product.size_6.to_i : 0
      s7_stock = product.size_7.present? ? product.size_7.to_i : 0
      s8_stock = product.size_8.present? ? product.size_8.to_i : 0
      s9_stock = product.size_9.present? ? product.size_9.to_i : 0
      s10_stock = product.size_10.present? ? product.size_10.to_i : 0
      s11_stock = product.size_11.present? ? product.size_11.to_i : 0
      s12_stock = product.size_12.present? ? product.size_12.to_i : 0
      s13_stock = product.size_13.present? ? product.size_13.to_i : 0
      if self.purchase_sale_type=="Return_type" || transaction_type.eql?('SaleReturn')
        total_stock = already_stock+self.quantity.to_f
      else
        total_stock = already_stock-self.quantity.to_f
      end
      ts2_stock = s2_stock-self.size_2.to_i
      ts3_stock = s3_stock-self.size_3.to_i
      ts4_stock = s4_stock-self.size_4.to_i
      ts5_stock = s5_stock-self.size_5.to_i
      ts6_stock = s6_stock-self.size_6.to_i
      ts7_stock = s7_stock-self.size_7.to_i
      ts8_stock = s8_stock-self.size_8.to_i
      ts9_stock = s9_stock-self.size_9.to_i
      ts10_stock = s10_stock-self.size_10.to_i
      ts11_stock = s11_stock-self.size_11.to_i
      ts12_stock = s12_stock-self.size_12.to_i
      ts13_stock = s13_stock-self.size_13.to_i

      product.update(stock: total_stock,size_2:ts2_stock,size_3:ts3_stock,size_4:ts4_stock,size_5:ts5_stock,size_6:ts6_stock,size_7:ts7_stock,size_8:ts8_stock,size_9:ts9_stock,size_10:ts10_stock,size_11:ts11_stock,size_12:ts12_stock,size_13:ts13_stock)
      # if Production.find_by_product_id(product).present?
      #   items=Production.find_by_product_id(product).materials.pluck(:item_id,:quantity).compact
      #   if items.present?
      #     items.each do |item|
      #       if item.first.present?
      #         stock=Item.find(item.first).stock
      #         total=stock.present? ? stock-(item.last*self.quantity.to_f) : 0-(item.last*self.quantity.to_f)
      #         Item.find(item.first).update(stock: total)
      #       end
      #     end
      #   end
      # end
      # if Production.find_by_product_id(product).present?
      #   products=Production.find_by_product_id(product).materials.pluck(:product_id,:quantity).compact
      #   if products.present?
      #     products.each do |product|
      #       if product.first.present?
      #         stock=Product.find(product.first).stock
      #         total=stock.present? ? stock-(product.last*self.quantity.to_f) : 0-(product.last*self.quantity.to_f)
      #         Product.find(product.first).update(stock: total,cost:self.cost_price,sale:self.sale_price)
      #       end
      #     end
      #   end
      # end

    end
  end

  def destroy_item_stock
    if self.item_id? and self.transaction_type=="Purchase"
      already_stock = item.stock.present? ? item.stock : 0
      if self.purchase_sale_type=="Return_type"
        total_stock = already_stock-self.quantity.to_f
      else
        total_stock = already_stock+self.quantity.to_f
      end
      quantity = (already_stock.to_f-self.quantity.to_f)
      cost = ((already_stock.to_f*self.product&.cost.to_f)-(self.quantity.to_f*self.cost_price.to_f))
      if quantity>0
      cost_price=cost/quantity
      else
        cost_price=self.product&.cost.to_f
      end
      item.update(stock: total_stock,cost:cost_price.to_f,sale:self.sale_price.to_f)
    elsif self.item_id?
      already_stock = item.stock.present? ? item.stock : 0
      if self.purchase_sale_type=="Return_type"
        total_stock = already_stock+self.quantity.to_f
      else
        total_stock = already_stock-self.quantity.to_f
      end
      item.update(stock: total_stock)
    end

    if self.product_id? and self.transaction_type=="Purchase"
      already_stock = product.stock.present? ? product.stock : 0
      if self.purchase_sale_type=="Return_type"
        total_stock = already_stock+self.quantity.to_f
      else
        total_stock = already_stock-self.quantity.to_f
      end
      quantity = (already_stock.to_f-self.quantity.to_f)
      cost = ((already_stock.to_f*self.product&.cost.to_f)-(self.quantity.to_f*self.cost_price.to_f))
      if quantity>0
      cost_price=cost/quantity
      else
        cost_price=self.product&.cost.to_f
      end
      product.update(stock: total_stock,cost:cost_price.to_f,sale:self.sale_price.to_f)
    elsif self.product_id?
      already_stock = product.stock.present? ? product.stock : 0
      if self.purchase_sale_type=="Return_type"
        total_stock = already_stock-self.quantity.to_f
      else
        total_stock = already_stock+self.quantity.to_f
      end
      quantity = (already_stock.to_f+self.quantity.to_f)
      cost = ((already_stock.to_f*self.product&.cost.to_f)+(self.quantity.to_f*self.cost_price.to_f))
      if quantity>0
      cost_price=cost/quantity
      else
        cost_price=self.product&.cost.to_f
      end
      product.update(stock: total_stock,cost:cost_price.to_f)
      # if Production.find_by_product_id(product).present?
      #   items=Production.find_by_product_id(product).materials.pluck(:item_id,:quantity).compact
      #   if items.present?
      #     items.each do |item|
      #       if item.first.present?
      #         stock=Item.find(item.first).stock
      #         total=stock.present? ? stock+(item.last*self.quantity.to_f) : 0+(item.last*self.quantity.to_f)
      #         Item.find(item.first).update(stock: total)
      #       end
      #     end
      #   end
      # end
      # if Production.find_by_product_id(product).present?
      #   products=Production.find_by_product_id(product).materials.pluck(:product_id,:quantity).compact
      #   if products.present?
      #     products.each do |product|
      #       if product.first.present?
      #         stock=Product.find(product.first).stock
      #         total=stock.present? ? stock+(product.last*self.quantity.to_f) : 0+(product.last*self.quantity.to_f)
      #         Product.find(product.first).update(stock: total)
      #       end
      #     end
      #   end
      # end
    end
  end

  def update_item_stock
    if self.product_id?
    # self.product.update(stock: total)
      # self.cost_price = product.cost.to_f
      # self.total_cost_price = product.cost.to_f*self.quantity
      # self.save!
    end
  end

  # Keeps stored balance_qty current whenever a cold-storage inward/outward item
  # is created, updated, or destroyed.
  def sync_cold_storage_balance_qty
    detail = purchase_sale_detail
    return unless detail && COLD_STORAGE_TYPES.include?(detail.transaction_type)

    self.class.recompute_cold_storage_balance(
      sys_user_id: detail.sys_user_id, product_id: product_id,
      size_13: size_13, size_10: size_10
    )

    # If a key field was edited, also refresh the OLD key so its inward rows heal.
    if saved_change_to_product_id? || saved_change_to_size_13? || saved_change_to_size_10?
      self.class.recompute_cold_storage_balance(
        sys_user_id: detail.sys_user_id,
        product_id: (saved_change_to_product_id? ? saved_change_to_product_id.first : product_id),
        size_13:   (saved_change_to_size_13?   ? saved_change_to_size_13.first   : size_13),
        size_10:   (saved_change_to_size_10?   ? saved_change_to_size_10.first   : size_10)
      )
    end
  end
end
