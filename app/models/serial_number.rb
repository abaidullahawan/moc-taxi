# frozen_string_literal: true

# One serial of a product_warranties row, with its side. The Warranties In and
# Warranties Out pages list the rows that moved their way (#movement) through
# warranties_in / warranties_out (WarrantySerial), which link back here by
# serial_number_id.
# Derived -- WarrantySerials writes these rows from the warranty's text box and
# its voucher, so they carry no paper trail of their own (ProductWarranty keeps
# one, and that is where a serial edit is logged).
class SerialNumber < ApplicationRecord
  include VoucherLinked

  SIDES = %w[purchase sale].freeze

  # Voucher kinds that bring a serial into stock and take it out, as
  # SerialStock counts them. A Damage / Settlement (SETTLEMENT_KINDS) counts by
  # its side: the purchase side takes the serial out of stock, as a purchase
  # return does; the sale side ends a sale, as a sale return does, without
  # bringing the serial back into stock (the goods are written off).
  # A serial stock-take (SerialAdjustment) writes off serials that left the
  # shelf with no record (WRITE_OFF_KINDS, out) and puts in serials of stock
  # that came with no invoice (OPENING_KINDS, in -- held in stock like a
  # bought serial: STOCKED_KINDS).
  WRITE_OFF_KINDS = %w[WriteOff].freeze
  OPENING_KINDS = %w[OpeningStock].freeze
  IN_KINDS  = (%w[Purchase InWard SaleReturn OutWardReturn] + OPENING_KINDS).freeze
  OUT_KINDS = (%w[Sale OutWard PurchaseReturn InwardReturn] + WRITE_OFF_KINDS).freeze
  SOLD_KINDS = %w[Sale OutWard].freeze
  BOUGHT_KINDS = %w[Purchase InWard].freeze
  STOCKED_KINDS = (BOUGHT_KINDS + OPENING_KINDS).freeze
  SALE_RETURN_KINDS = %w[SaleReturn OutWardReturn].freeze
  PURCHASE_RETURN_KINDS = %w[PurchaseReturn InwardReturn].freeze
  SETTLEMENT_KINDS = %w[Damage Settlement].freeze

  # Which way a row moved its serial. In: a purchase, or a serial coming back
  # on a sale return or a customer-side Damage / Settlement. Out: a sale, or a
  # serial going back on a purchase return or a supplier-side Damage /
  # Settlement. A side's returns and damages move against it (AGAINST_SIDE).
  # Warranties In and Warranties Out list by it (warranties_in /
  # warranties_out, kept by WarrantySerials).
  MOVEMENTS = %w[in out].freeze
  SIDE_MOVEMENT = { 'purchase' => 'in', 'sale' => 'out' }.freeze
  AGAINST_SIDE = { 'purchase' => PURCHASE_RETURN_KINDS + SETTLEMENT_KINDS + WRITE_OFF_KINDS,
                   'sale' => SALE_RETURN_KINDS + SETTLEMENT_KINDS }.freeze

  # The warranty pages' reconciliation cards, per movement: the side and
  # voucher kinds each one counts. After them comes Remaining -- the serials
  # purchased and still in stock (status_sql('purchase') = 'in_stock').
  CARDS = {
    'in' => [
      { key: 'purchase', label: 'Purchase', hint: 'bought from suppliers', side: 'purchase', kinds: BOUGHT_KINDS },
      { key: 'sale_return', label: 'Sale Return', hint: 'taken back from customers', side: 'sale',
        kinds: SALE_RETURN_KINDS },
      { key: 'sale_settlement', label: 'Sale Damage / Settlement', hint: 'taken back from customers as damaged',
        side: 'sale', kinds: SETTLEMENT_KINDS },
      { key: 'opening_stock', label: 'Added at stock-take', hint: 'on the shelf with no invoice: opening stock',
        side: 'purchase', kinds: OPENING_KINDS, optional: true }
    ],
    'out' => [
      { key: 'sale', label: 'Sale', hint: 'sold to customers', side: 'sale', kinds: SOLD_KINDS },
      { key: 'purchase_return', label: 'Purchase Return', hint: 'sent back to suppliers', side: 'purchase',
        kinds: PURCHASE_RETURN_KINDS },
      { key: 'purchase_settlement', label: 'Purchase Damage / Settlement', hint: 'sent back to suppliers as damaged',
        side: 'purchase', kinds: SETTLEMENT_KINDS },
      { key: 'write_off', label: 'Written off at stock-take', hint: 'not on the shelf, left with no record',
        side: 'purchase', kinds: WRITE_OFF_KINDS, optional: true }
    ]
  }.freeze

  # What a page's status filter and tiles offer, per side.
  STATUSES = {
    'purchase' => { 'in_stock' => 'In stock', 'sold' => 'Sold', 'returned' => 'Returned to supplier',
                    'damaged' => 'Damaged', 'written_off' => 'Written off' },
    'sale' => { 'sold' => 'Sold', 'returned' => 'Returned by customer', 'damaged' => 'Damaged' }
  }.freeze

  belongs_to :product
  belongs_to :product_warranty
  belongs_to :sys_user, optional: true
  belongs_to :purchase, optional: true
  belongs_to :sale, optional: true
  belongs_to :sale_return, optional: true
  belongs_to :purchase_return, optional: true
  belongs_to :settlement, optional: true
  belongs_to :serial_adjustment, optional: true

  scope :purchase_side, -> { where(side: 'purchase') }
  scope :sale_side, -> { where(side: 'sale') }

  # The serial's standing, as SQL over every row of the same serial and product
  # (index [title, product_id]), so the list, its filter and its tiles share one
  # definition. NULL for a row that has no standing of its own (a return or a
  # damage row, which its type already says). Warranties In / Out read it
  # through their serial_number_id (WarrantySerial.status_sql).
  #
  #   purchase side, a bought row (or one a stock-take put in, STOCKED_KINDS):
  #     in_stock while more came in than went out and this row is among the
  #     newest that many purchases of the serial -- one bought again after it
  #     was sold (entered before a re-purchase was refused) is in stock on its
  #     later purchase only, so it counts once; otherwise returned when the
  #     last unit out went back to the supplier, damaged when it went on a
  #     supplier-side Damage / Settlement, written_off when a stock-take wrote
  #     it off, else sold.
  #   sale side, a sold row: returned when the next sale-side event of the
  #     serial after this sale is a sale return, damaged when it is a
  #     customer-side Damage / Settlement, else sold.
  def self.status_sql(side)
    t = quoted_table_name
    same = "e.title = #{t}.title AND e.product_id = #{t}.product_id"
    settled = ->(on) { "(e.side = #{connection.quote(on)} AND e.serial_type IN (#{quoted_list(SETTLEMENT_KINDS)}))" }
    if side.to_s == 'purchase'
      out = "(e.serial_type IN (#{quoted_list(OUT_KINDS)}) OR #{settled.call('purchase')})"
      net = "(SELECT COALESCE(SUM(CASE WHEN e.serial_type IN (#{quoted_list(IN_KINDS)}) THEN 1 " \
            "WHEN #{out} THEN -1 ELSE 0 END), 0) " \
            "FROM #{t} e WHERE #{same})"
      # Purchases of the serial after this one.
      later = "(SELECT COUNT(*) FROM #{t} e WHERE #{same} AND e.serial_type IN (#{quoted_list(STOCKED_KINDS)}) " \
              "AND (e.voucher_date > #{t}.voucher_date OR (e.voucher_date = #{t}.voucher_date AND e.id > #{t}.id)))"
      # How the last unit out left, as the status it gives.
      last_out = "(SELECT CASE WHEN e.serial_type IN (#{quoted_list(PURCHASE_RETURN_KINDS)}) THEN 'returned' " \
                 "WHEN e.serial_type IN (#{quoted_list(SETTLEMENT_KINDS)}) THEN 'damaged' " \
                 "WHEN e.serial_type IN (#{quoted_list(WRITE_OFF_KINDS)}) THEN 'written_off' ELSE 'sold' END " \
                 "FROM #{t} e WHERE #{same} AND #{out} ORDER BY e.voucher_date DESC, e.id DESC LIMIT 1)"
      "CASE WHEN #{t}.serial_type IN (#{quoted_list(STOCKED_KINDS)}) THEN " \
        "CASE WHEN #{net} > #{later} THEN 'in_stock' ELSE COALESCE(#{last_out}, 'sold') END END"
    else
      sale_event = "(e.serial_type IN (#{quoted_list(SOLD_KINDS + SALE_RETURN_KINDS)}) OR #{settled.call('sale')})"
      after = "(e.voucher_date > #{t}.voucher_date OR (e.voucher_date = #{t}.voucher_date AND e.id > #{t}.id))"
      # What the next sale-side event after this sale did to it, as a status.
      next_event = "(SELECT CASE WHEN e.serial_type IN (#{quoted_list(SALE_RETURN_KINDS)}) THEN 'returned' " \
                   "WHEN e.serial_type IN (#{quoted_list(SETTLEMENT_KINDS)}) THEN 'damaged' ELSE 'sold' END " \
                   "FROM #{t} e WHERE #{same} AND #{sale_event} AND #{after} ORDER BY e.voucher_date, e.id LIMIT 1)"
      "CASE WHEN #{t}.serial_type IN (#{quoted_list(SOLD_KINDS)}) THEN COALESCE(#{next_event}, 'sold') END"
    end
  end

  # { product_id => serials in stock } for +product_ids+ (every product with
  # a serial row when nil): the count of rows status_sql('purchase') calls
  # in_stock, in one grouped pass rather than its subqueries per row, so a
  # list can set it beside each product's stock. Per serial: its bought rows
  # are in stock, newest first, while its ins less outs (net) exceed the
  # purchases after them -- min(max(net, 0), bought) of them.
  def self.in_stock_counts(product_ids = nil)
    return {} if product_ids && product_ids.empty?

    out = "(serial_type IN (#{quoted_list(OUT_KINDS)}) OR " \
          "(side = #{connection.quote('purchase')} AND serial_type IN (#{quoted_list(SETTLEMENT_KINDS)})))"
    per_serial = unscoped.group(:product_id, :title).select(
      :product_id,
      Arel.sql("SUM(CASE WHEN serial_type IN (#{quoted_list(IN_KINDS)}) THEN 1 WHEN #{out} THEN -1 ELSE 0 END) AS net"),
      Arel.sql("SUM(CASE WHEN serial_type IN (#{quoted_list(STOCKED_KINDS)}) THEN 1 ELSE 0 END) AS bought")
    )
    per_serial = per_serial.where(product_id: product_ids) if product_ids
    connection.select_rows(
      "SELECT x.product_id, SUM(LEAST(GREATEST(x.net, 0), x.bought)) FROM (#{per_serial.to_sql}) x GROUP BY x.product_id"
    ).to_h { |id, n| [id.to_i, n.to_i] }
  end

  # The standing of a row of either side, by its side's status_sql -- the
  # both-sides page (ProductWarrantiesController#index) lists the two together.
  # The keys repeat across sides ('sold', 'returned', 'damaged') and mean
  # different things, so read it with the row's side.
  def self.side_status_sql
    t = quoted_table_name
    "CASE #{t}.side " \
      "WHEN #{connection.quote('purchase')} THEN (#{status_sql('purchase')}) " \
      "WHEN #{connection.quote('sale')} THEN (#{status_sql('sale')}) END"
  end

  # Warranty runs from the voucher date for the product's warranty_months.
  # EXISTS rather than a join, so it never collides with the products join a
  # Ransack filter (product_item_type_id_eq) adds.
  def self.warranty_period_sql(compare = nil)
    t = quoted_table_name
    sql = "EXISTS (SELECT 1 FROM products wp WHERE wp.id = #{t}.product_id AND wp.warranty_months > 0"
    sql += " AND DATE_ADD(#{t}.voucher_date, INTERVAL wp.warranty_months MONTH) #{compare} ?" if compare
    "#{sql})"
  end

  scope :under_warranty, ->(now = Time.current) { where(warranty_period_sql('>='), now) }
  scope :warranty_expired, ->(now = Time.current) { where(warranty_period_sql('<'), now) }
  scope :without_warranty_period, -> { where.not(Arel.sql(warranty_period_sql)) }

  def self.quoted_list(values)
    values.map { |v| connection.quote(v) }.join(', ')
  end

  # 'in' / 'out' for a row of +side+ and voucher +kind+; nil with no side.
  def self.movement_of(side, kind)
    usual = SIDE_MOVEMENT[side.to_s]
    return unless usual

    AGAINST_SIDE.fetch(side.to_s).include?(kind.to_s) ? (MOVEMENTS - [usual]).first : usual
  end

  # The same as SQL over +table+ (a name or an alias): NULL with no side.
  def self.movement_sql(table = quoted_table_name)
    kind = "COALESCE(#{table}.serial_type, '')"
    branches = SIDE_MOVEMENT.map do |side, usual|
      against = (MOVEMENTS - [usual]).first
      "WHEN #{connection.quote(side)} THEN CASE WHEN #{kind} IN (#{quoted_list(AGAINST_SIDE.fetch(side))}) " \
        "THEN #{connection.quote(against)} ELSE #{connection.quote(usual)} END"
    end
    "CASE #{table}.side #{branches.join(' ')} END"
  end

  # The card a row of +movement+ and voucher +kind+ counts under, nil for a
  # kind no card names (a sale deal, a legacy row with no kind). Within one
  # movement the cards' kinds do not overlap, so the kind alone picks it --
  # which is all a side table, holding one movement, can tell.
  def self.card_for(movement, kind)
    CARDS.fetch(movement.to_s, []).find { |card| card[:kinds].include?(kind.to_s) }
  end

  def movement
    self.class.movement_of(side, serial_type)
  end

  # Set by the list's select (status_sql AS warranty_status) when present.
  def status
    has_attribute?(:warranty_status) ? self[:warranty_status] : nil
  end

  def warranty_until
    months = product&.warranty_months.to_i
    return if months <= 0 || voucher_date.nil?

    voucher_date + months.months
  end
end
