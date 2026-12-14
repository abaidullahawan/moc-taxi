# frozen_string_literal: true

require 'securerandom'

# A serial stock-take of one product tracked by serial: the serials on the
# shelf, scanned, against the serials the system holds in stock (the
# warranty pages' Remaining: SerialNumber.status_sql('purchase') in_stock).
# Saving makes the two agree without touching the stock figure:
#
#   * a serial in stock that is not on the shelf left with no record. It goes
#     first on the product's sales that carry fewer serials than units -- the
#     oldest sale first, and only a serial bought on or before that sale's
#     date (fill_sales) -- and the rest are written off (a SerialAdjustment
#     WriteOff);
#   * a serial on the shelf that the system never had is put in stock (an
#     OpeningStock adjustment): stock that came in with no invoice;
#   * a scanned serial the system knows otherwise -- sold, written off, or
#     another product's -- is refused, with why (as a sale would say it); its
#     invoice needs fixing first.
#
# When the serials left in stock (kept + added) are not the stock figure, the
# plan says so, and saving needs accept_gap: the stock figure itself may be
# wrong.
#
#   plan = SerialStockTake.plan(product, "SER1\nSER2")
#   SerialStockTake.apply!(product, "SER1\nSER2", user_name: 'ewsAdmin')  # => batch
#   SerialStockTake.undo!(batch)
class SerialStockTake
  class Refused < StandardError; end

  Fill = Struct.new(:sale_id, :sale_date, :missing, :units, keyword_init: true) do
    def serials
      units.map { |unit| unit[:title] }
    end
  end

  Plan = Struct.new(:product, :stock, :in_stock, :kept, :added, :refused, :fills, :write_off, keyword_init: true) do
    def filled_count
      fills.sum { |fill| fill.serials.size }
    end

    def removed_count
      filled_count + write_off.size
    end

    # Serials in stock once saved.
    def after
      kept.size + added.size
    end

    def gap
      after - stock
    end

    def gap?
      gap.abs >= ProductStockMovement::EPSILON
    end

    def changes?
      removed_count.positive? || added.any?
    end
  end

  # A phone on the shelf may be scanned by any of its numbers: an IMEI 2,
  # serial or EID counts as the unit's IMEI 1 (Imei.resolve_text), so both entry points resolve it first.
  def self.plan(product, scanned, fill_sales: true)
    scanned, = Imei.resolve_text(scanned, product.id)
    new(product).plan(scanned, fill_sales: fill_sales)
  end

  # Saves the plan: returns the batch, or raises Refused.
  def self.apply!(product, scanned, user_name: nil, user_id: nil, note: nil, fill_sales: true, accept_gap: false)
    scanned, = Imei.resolve_text(scanned, product.id)
    new(product).apply!(scanned, user_name: user_name, user_id: user_id, note: note, fill_sales: fill_sales,
                                 accept_gap: accept_gap)
  end

  # Takes a stock-take back: the serials it put on sales come off them, and
  # its write-offs and additions are archived. Refused when a serial it added
  # has gone out since (the system never had it before, so any invoice taking
  # it out came after) -- that invoice would be left with a serial never in
  # stock.
  def self.undo!(batch)
    adjustments = SerialAdjustment.in_batch(batch).to_a
    raise Refused, 'That stock-take is not there any more.' if adjustments.empty?

    product_ids = adjustments.map(&:product_id).uniq
    SerialAdjustment.transaction do
      adjustments.select { |a| a.kind == 'OpeningStock' }.each do |adjustment|
        titles = adjustment.serial_titles
        gone = SerialNumber.where(product_id: adjustment.product_id, title: titles,
                                  serial_type: SerialNumber::OUT_KINDS).pluck(:title)
        if gone.any?
          raise Refused, "#{gone.uniq.join(', ')} went out after this stock-take put #{gone.size == 1 ? 'it' : 'them'} " \
                         'in stock. Change that invoice first.'
        end
      end

      adjustments.each do |adjustment|
        adjustment.filled_list.each { |fill| take_off_sale(fill) }
        adjustment.destroy!
      end
    end
    reconcile_lists(product_ids)
    product_ids
  end

  # Tracked products whose serials in stock are not their stock, with what a
  # stock-take of each starts from: [{ product:, stock:, in_stock:, missing: }]
  # -- missing is the serials their sales are short of.
  def self.mismatched
    products = Product.where(with_serial: true).to_a
    counts = SerialNumber.in_stock_counts(products.map(&:id))
    off = products.select { |p| (counts.fetch(p.id, 0) - p.stock.to_f).abs >= ProductStockMovement::EPSILON }
    missing = short_sale_counts(off.map(&:id))
    off.map { |p| { product: p, stock: p.stock.to_f, in_stock: counts.fetch(p.id, 0), missing: missing.fetch(p.id, 0) } }
       .sort_by { |row| [-(row[:in_stock] - row[:stock]).abs, row[:product].title.to_s] }
  end

  # { product_id => serials missing on its sales } for these products.
  def self.short_sale_counts(product_ids)
    return {} if product_ids.empty?

    short_sales(product_ids).each_with_object(Hash.new(0)) { |row, out| out[row[:product_id]] += row[:missing] }
  end

  # The sales of these products that carry fewer serials than units: one row
  # per sale and product, { sale_id:, product_id:, sale_date:, missing: },
  # the oldest sale first. Return lines on a sale do not count.
  def self.short_sales(product_ids)
    lines = ProductStockMovement.sale_lines(returns: false)
    return [] unless lines

    units = lines.where(product_id: product_ids, sale_id: Sale.where(kind: SerialNumber::SOLD_KINDS).select(:id))
                 .group(:sale_id, :product_id).sum(:quantity)
    return [] if units.empty?

    serials = SerialNumber.where(sale_id: units.keys.map(&:first).uniq, product_id: product_ids,
                                 serial_type: SerialNumber::SOLD_KINDS).group(:sale_id, :product_id).count
    dates = Sale.where(id: units.keys.map(&:first).uniq).pluck(:id, :created_at).to_h
    units.filter_map do |(sale_id, product_id), quantity|
      missing = quantity.to_f.floor - serials.fetch([sale_id, product_id], 0)
      { sale_id: sale_id, product_id: product_id, sale_date: dates[sale_id], missing: missing } if missing.positive?
    end.sort_by { |row| [row[:sale_date] || Time.zone.at(0), row[:sale_id]] }
  end

  # MobileShop keeps a product's serials in stock in products.warranty_list
  # (VoucherPersistence#reconcile_serial_lists); keep it in step here too.
  def self.reconcile_lists(product_ids)
    return unless PosSetting.first&.sys_type.to_s == 'MobileShop'

    Product.where(id: product_ids).find_each do |product|
      list = SerialStock.stock_list(product.id).join("\r\n")
      product.update_column(:warranty_list, list) unless product.warranty_list.to_s == list
    end
  end

  # One fill taken back: its serials off the sale's warranty row; a row the
  # stock-take made goes if that leaves it empty.
  def self.take_off_sale(fill)
    warranty = ProductWarranty.find_by(id: fill['warranty_id'])
    return unless warranty

    gone = fill['serials'].map { |s| s.to_s.upcase }.to_set
    left = WarrantySerials.serial_lines(warranty.serial).reject { |s| gone.include?(s.upcase) }
    if left.empty? && fill['created']
      warranty.destroy!
    else
      warranty.update!(serial: left.join("\r\n"))
    end
  end

  attr_reader :product

  def initialize(product)
    @product = product
  end

  # A serial entered on two purchases (before a re-purchase was refused) can
  # be in stock twice: one unit on the shelf keeps one, the others leave.
  def plan(scanned, fill_sales: true)
    on_shelf = WarrantySerials.serial_lines(scanned)
    units = in_stock_units
    by_key = units.group_by { |unit| unit[:title].upcase }

    kept = on_shelf.filter_map { |s| by_key[s.upcase]&.first&.fetch(:title) }
    unknown = on_shelf.reject { |s| by_key.key?(s.upcase) }
    known = known_serials(unknown)
    added = unknown.reject { |s| known.include?(s.upcase) }
    refused = refusals(unknown.select { |s| known.include?(s.upcase) })

    kept_keys = kept.map(&:upcase).to_set
    leaving = by_key.flat_map { |key, list| kept_keys.include?(key) ? list.drop(1) : list }
                    .sort_by { |unit| [unit[:at] || Time.zone.at(0), unit[:title].to_s] }
    fills = fill_sales ? fill(leaving) : []
    filled = fills.flat_map(&:units)
    write_off = leaving.reject { |unit| filled.any? { |taken| taken.equal?(unit) } }.map { |unit| unit[:title] }

    Plan.new(product: product, stock: product.stock.to_f, in_stock: units.map { |unit| unit[:title] },
             kept: kept, added: added, refused: refused, fills: fills, write_off: write_off)
  end

  def apply!(scanned, user_name: nil, user_id: nil, note: nil, fill_sales: true, accept_gap: false)
    plan = plan(scanned, fill_sales: fill_sales)
    raise Refused, plan.refused.join(' ') if plan.refused.any?
    raise Refused, 'Nothing to change: the serials in stock are the ones on the shelf.' unless plan.changes?
    if plan.gap? && !accept_gap
      raise Refused, "After this #{plan.after} #{'serial'.pluralize(plan.after)} would be in stock, but the stock is " \
                     "#{format_qty(plan.stock)}. Tick \"Save anyway\" if the stock figure is what is wrong."
    end

    batch = SecureRandom.hex(8)
    shared = { product_id: product.id, batch: batch, user_id: user_id, user_name: user_name, note: note.presence,
               stock_at: plan.stock, in_stock_before: plan.in_stock.size, kept: plan.kept.join("\n") }
    SerialAdjustment.transaction do
      if plan.removed_count.positive?
        adjustment = SerialAdjustment.create!(shared.merge(kind: 'WriteOff'))
        fills = plan.fills.map { |fill| put_on_sale(fill) }
        adjustment.update!(filled: fills.to_json) if fills.any?
        add_row(adjustment, plan.write_off) if plan.write_off.any?
      end
      add_row(SerialAdjustment.create!(shared.merge(kind: 'OpeningStock')), plan.added) if plan.added.any?
    end
    self.class.reconcile_lists([product.id])
    batch
  end

  private

  # The units of this product in stock, the oldest bought first:
  # [{ title:, at: }] -- the rows status_sql calls in_stock, as many as the
  # Remaining count (a serial entered on two purchases can be two).
  def in_stock_units
    in_stock = Arel.sql("(#{SerialNumber.status_sql('purchase')}) = #{SerialNumber.connection.quote('in_stock')}")
    SerialNumber.where(product_id: product.id).where(in_stock).order(:voucher_date, :id)
                .pluck(:title, :voucher_date)
                .map { |title, at| { title: title, at: at } }
  end

  # Serials (upcased) any live voucher holds, under any product.
  def known_serials(serials)
    return Set.new if serials.empty?

    SerialNumber.where(title: serials).distinct.pluck(:title).map(&:upcase).to_set
  end

  # Why each of these known serials cannot be kept on the shelf, as a sale
  # would refuse it.
  def refusals(serials)
    return [] if serials.empty?

    SerialStock.refusals(serials, side: 'sale', refused: 'Not in stock — the system has it as sold or written off',
                                  product_id: product.id)
  end

  # The leaving units put on the sales short of them: the oldest sale first,
  # each taking units bought on or before its date, oldest first -- and a
  # serial on one sale only.
  def fill(leaving)
    pool = leaving.dup
    used = Set.new
    self.class.short_sales([product.id]).filter_map do |row|
      next if pool.empty?

      taken = []
      pool.reject! do |unit|
        key = unit[:title].upcase
        next false if taken.size >= row[:missing] || used.include?(key)
        next false if row[:sale_date] && unit[:at] && unit[:at] > row[:sale_date]

        used << key
        taken << unit
        true
      end
      Fill.new(sale_id: row[:sale_id], sale_date: row[:sale_date], missing: row[:missing], units: taken) if taken.any?
    end
  end

  # Appends a fill's serials to the sale's warranty row of this product (a
  # new row when it has none) and says where they went, for the undo.
  def put_on_sale(fill)
    warranty = ProductWarranty.where(sale_id: fill.sale_id, product_id: product.id).order(:id).first
    created = warranty.nil?
    warranty ||= ProductWarranty.new(sale_id: fill.sale_id, product_id: product.id, serial: '')
    lines = WarrantySerials.serial_lines(warranty.serial) + fill.serials
    warranty.serial = lines.join("\r\n")
    warranty.save!
    { 'sale_id' => fill.sale_id, 'warranty_id' => warranty.id, 'created' => created, 'serials' => fill.serials }
  end

  # The serials as warranty rows of the adjustment. A row holds each serial
  # once, so a serial written off twice (in stock twice) takes a second row.
  def add_row(adjustment, serials)
    seen = Hash.new(0)
    rows = serials.group_by { |s| seen[s.upcase] += 1 }
    rows.each_value do |list|
      adjustment.product_warranties.create!(product_id: product.id, serial: list.join("\r\n"))
    end
  end

  def format_qty(value)
    (value % 1).zero? ? value.to_i.to_s : value.to_s
  end
end
