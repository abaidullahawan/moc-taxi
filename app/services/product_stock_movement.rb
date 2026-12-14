# frozen_string_literal: true

# What a product took in on the purchase side and gave out on the sale side,
# read back from the documents that moved its stock, and whether
# products.stock still agrees with them (the products list's In / Out columns
# and its Stock OK / Mismatch tabs).
#
# Each side is net of its own returns and damage, so In - Out is the stock the
# documents account for. Every source copies the stock rule of the line model
# it reads, so the sum is exactly what those models' create_item_stock did to
# products.stock:
#
#   in   Opening stock     + the stock a product was created with, as
#                            StockLoggable logged it (products older than
#                            product_stock_logs have no such row)
#        Purchases         + PurchaseItem, less its Return_type lines
#        Purchase returns  - PurchaseReturnItem, plus a Return_type PurchaseItem
#        Purchase damage   - SettlementItem on a supplier-side settlement
#                            (not a Production one)
#        Production made   + the product a daily production made: the
#                            Return_type line on its Production settlement
#        Production used   - the materials it used: the voucher's other lines
#        Transfers in      + ProductStockExchange into this product
#        Buffer            + products.buffer_qty: stock the vouchers do not
#                            explain, accepted from the Mismatch tab (may be
#                            negative)
#   out  Sales             + SaleItem, less its return lines
#        Sale returns      - SaleReturnItem, plus a return line on a sale
#                            (SaleItem Return_type or kind SaleReturn)
#        Sale damage         SettlementItem on a customer-side settlement: the
#                            goods are written off and never re-enter stock,
#                            so they stay out; listed, not counted
#        Transfers out     + ProductStockExchange out of this product
#
# Archived lines gave their stock back when they were archived, and
# paranoia's default scope leaves them out here as well. A tenant whose schema
# lacks one of the tables simply has nothing from that source.
#
# Not counted, because no line records them: hand edits of the stock field
# and the brick-kiln production paths (DailyBook, SalaryDetail). A product
# they touched shows as a mismatch, which is what the tab is there to find,
# until a buffer accounting for the difference is saved on it.
module ProductStockMovement
  # Quantities are floats; stocks closer than this are the same.
  EPSILON = 0.001

  # One line of an In / Out hover card.
  #   side     :in or :out, the card it is listed on
  #   sign     +1 adds to that side's total, -1 takes off it (returns, damage)
  #   counted  false for a line shown for reference only (sale damage)
  #   always   listed at zero too; the rest only when they have a quantity
  #   parts    the [relation, product id column] pairs it sums `quantity` over
  class Source
    attr_reader :key, :label, :side, :sign, :parts

    def initialize(key:, label:, side:, parts:, sign: 1, counted: true, always: true)
      @key = key
      @label = label
      @side = side
      @parts = parts
      @sign = sign
      @counted = counted
      @always = always
    end

    def counted?
      @counted
    end

    def always?
      @always
    end

    # What +quantity+ of this source does to its side's total.
    def contribution(quantity)
      counted? ? sign * quantity : 0.0
    end
  end

  SOURCES = [
    Source.new(key: :opening, label: 'Opening stock', side: :in, always: false,
               parts: -> { [[opening_logs, 'product_stock_logs.stockable_id']] }),
    Source.new(key: :purchase, label: 'Purchases', side: :in,
               parts: -> { [[purchase_lines(returns: false), 'purchase_items.product_id']] }),
    Source.new(key: :purchase_return, label: 'Purchase returns', side: :in, sign: -1,
               parts: -> {
                 [[table(PurchaseReturnItem), 'purchase_return_items.product_id'],
                  [purchase_lines(returns: true), 'purchase_items.product_id']]
               }),
    Source.new(key: :purchase_damage, label: 'Purchase damage / settlement', side: :in, sign: -1,
               parts: -> { [[settlement_lines(:purchase), 'settlement_items.product_id']] }),
    Source.new(key: :production_made, label: 'Production made', side: :in, always: false,
               parts: -> { [[production_lines(made: true), 'settlement_items.product_id']] }),
    Source.new(key: :production_used, label: 'Production used', side: :in, sign: -1, always: false,
               parts: -> { [[production_lines(made: false), 'settlement_items.product_id']] }),
    Source.new(key: :transfer_in, label: 'Transfers in', side: :in, always: false,
               parts: -> { [[table(ProductStockExchange), 'product_stock_exchanges.product_recipient_id']] }),
    # A figure on the product itself, not a line table: .breakdown reads it
    # off the product and .side_sql off the column, so it has no parts.
    Source.new(key: :buffer, label: 'Buffer', side: :in, parts: -> { [] }),
    Source.new(key: :sale, label: 'Sales', side: :out,
               parts: -> { [[sale_lines(returns: false), 'sale_items.product_id']] }),
    Source.new(key: :sale_return, label: 'Sale returns', side: :out, sign: -1,
               parts: -> {
                 [[table(SaleReturnItem), 'sale_return_items.product_id'],
                  [sale_lines(returns: true), 'sale_items.product_id']]
               }),
    Source.new(key: :sale_damage, label: 'Sale damage / settlement', side: :out, counted: false,
               parts: -> { [[settlement_lines(:sale), 'settlement_items.product_id']] }),
    Source.new(key: :transfer_out, label: 'Transfers out', side: :out, always: false,
               parts: -> { [[table(ProductStockExchange), 'product_stock_exchanges.product_id']] })
  ].freeze

  # One product's figures, as the list shows them.
  class Figures
    attr_reader :stock

    def initialize(stock, quantities)
      @stock = stock.to_f
      @quantities = quantities
    end

    def [](key)
      @quantities.fetch(key, 0.0)
    end

    # Net taken in on the purchase side.
    def in_total
      side_total(:in)
    end

    # Net given out on the sale side.
    def out_total
      side_total(:out)
    end

    # What the documents say the stock should be.
    def expected
      in_total - out_total
    end

    # How far products.stock is from that: positive = more on hand than the
    # documents account for.
    def difference
      stock - expected
    end

    def matches?
      difference.abs < EPSILON
    end

    # The buffer that would make the stock match: what is saved now, plus the
    # difference still unexplained.
    def suggested_buffer
      self[:buffer] + difference
    end

    # The sources the hover card lists for +side+ (:in or :out), as
    # [source, quantity].
    def rows(side)
      SOURCES.filter_map do |source|
        next unless source.side == side

        quantity = self[source.key]
        [source, quantity] if source.always? || quantity.abs >= EPSILON
      end
    end

    private

    def side_total(side)
      SOURCES.sum { |source| source.side == side ? source.contribution(self[source.key]) : 0.0 }
    end
  end

  module_function

  # { product id => Figures } for these products, one grouped query per
  # source table.
  def breakdown(products)
    products = Array(products)
    ids = products.map(&:id).uniq
    quantities = Hash.new { |hash, id| hash[id] = Hash.new(0.0) }

    if ids.any?
      SOURCES.each do |source|
        parts(source).each do |relation, column|
          relation.where(column => ids).group(column)
                  .sum("#{relation.klass.table_name}.quantity")
                  .each { |id, quantity| quantities[id][source.key] += quantity.to_f }
        end
      end
    end

    products.each { |product| quantities[product.id][:buffer] = product[:buffer_qty].to_f }
    products.to_h { |product| [product.id, Figures.new(product.stock, quantities[product.id])] }
  end

  # How many of +relation+'s products sit on each stock tab, in one query.
  # Read for +branch_ids+: Zero stock by their stock (see .zero_sql), Stock OK
  # and Mismatch out of the products they hold (see .held_sql).
  def tab_counts(relation, branch_ids = nil)
    held = held_sql(branch_ids)
    total, ok, zero = Product.where(id: relation.unscope(:order).select(:id))
                             .pick(Arel.sql("COALESCE(SUM(CASE WHEN #{held} THEN 1 ELSE 0 END), 0)"),
                                   Arel.sql("COALESCE(SUM(CASE WHEN #{held} AND #{matching_sql} THEN 1 ELSE 0 END), 0)"),
                                   Arel.sql("COALESCE(SUM(CASE WHEN #{zero_sql(branch_ids)} THEN 1 ELSE 0 END), 0)"))
    { stock_ok: ok.to_i, mismatch: total.to_i - ok.to_i, zero_stock: zero.to_i }
  end

  # The products row being read is one of +branch_ids+' (public ids; nil =
  # every branch): every product for the whole company, else one with stock
  # in them -- a branch's staff are not shown the products only another
  # branch holds.
  def held_sql(branch_ids = nil)
    BranchStock.all_branches?(branch_ids) ? '(1 = 1)' : "NOT (#{zero_sql(branch_ids)})"
  end

  # products.stock agrees with In - Out. Correlated on products.id, so it
  # filters any products relation, Ransack's included.
  def matching_sql
    "ABS(COALESCE(products.stock, 0) - #{expected_sql}) < #{EPSILON}"
  end

  # The stock in +branch_ids+ (public ids; nil = every branch, the total) is
  # zero: the navbar's branch pick narrows the products list to what that
  # branch holds (BranchStock.stock_sql).
  def zero_sql(branch_ids = nil)
    "ABS(#{BranchStock.stock_sql(Product, branch_ids)}) < #{EPSILON}"
  end

  # In - Out for the products row being read.
  def expected_sql
    "(#{side_sql(:in)} - #{side_sql(:out)})"
  end

  # One side's total for the products row being read: each counted source
  # added or taken off by its sign.
  def side_sql(side)
    terms = SOURCES.select { |source| source.side == side && source.counted? }.flat_map do |source|
      parts(source).map do |relation, column|
        sum = relation.where("#{column} = products.id")
                      .select("COALESCE(SUM(#{relation.klass.table_name}.quantity), 0)").to_sql
        "#{source.sign.negative? ? '-' : '+'} (#{sum})"
      end
    end
    terms << '+ COALESCE(products.buffer_qty, 0)' if side == :in && buffer_column?
    "(0 #{terms.join(' ')})"
  end

  # products.buffer_qty, on this tenant (AddBufferQtyToProducts).
  def buffer_column?
    Product.connection.schema_cache.columns_hash(Product.table_name).key?('buffer_qty')
  end

  # A source's [relation, column] pairs on this tenant (tables it lacks drop out).
  def parts(source)
    source.parts.call.select { |relation, _| relation }
  end

  def table(model)
    model.all if model.table_exists?
  end

  def opening_logs
    table(ProductStockLog)&.where(stockable_type: 'Product', note: StockLoggable::OPENING_STOCK_NOTE)
  end

  # SaleItem#create_item_stock puts a line back into stock when it is a
  # Return_type line or a SaleReturn kind, and takes it out otherwise
  # (unset fields included).
  def sale_lines(returns:)
    rel = table(SaleItem) or return
    return_line = "(COALESCE(sale_items.purchase_sale_type, 0) = #{SaleItem.purchase_sale_types['Return_type']} " \
                  "OR COALESCE(sale_items.kind, -1) = #{SaleItem.kinds['SaleReturn']})"
    rel.where(returns ? return_line : "NOT #{return_line}")
  end

  # PurchaseItem#create_item_stock takes a Return_type line out of stock and
  # puts every other line in, whatever its kind.
  def purchase_lines(returns:)
    rel = table(PurchaseItem) or return
    return_line = "COALESCE(purchase_items.purchase_sale_type, 0) = #{PurchaseItem.purchase_sale_types['Return_type']}"
    rel.where(returns ? return_line : "NOT (#{return_line})")
  end

  # The direction is on the voucher. Joined by hand rather than through the
  # association, so an archived voucher's default scope cannot hide which side
  # a line was on.
  def settlement_lines(direction, production: false)
    rel = table(SettlementItem) or return
    return unless Settlement.table_exists?

    kind = "COALESCE(settlements.kind, 0) = #{Settlement.kinds['Production']}"
    rel.joins('INNER JOIN settlements ON settlements.id = settlement_items.settlement_id')
       .where(settlements: { direction: Settlement.directions.fetch(direction.to_s) })
       .where(production ? kind : "NOT (#{kind})")
  end

  # A daily production's voucher (Settlement kind Production, supplier side):
  # SettlementItem#produced? lines put the product made into stock, the rest
  # take the materials used out.
  def production_lines(made:)
    rel = settlement_lines(:purchase, production: true) or return
    made_line = "COALESCE(settlement_items.purchase_sale_type, 0) = #{SettlementItem.purchase_sale_types['Return_type']}"
    rel.where(made ? made_line : "NOT (#{made_line})")
  end
end
