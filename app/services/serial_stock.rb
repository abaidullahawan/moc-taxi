# frozen_string_literal: true

require 'set'

# Which serials a voucher form must not take again — the check legacy
# serail_number_validation (common.js) made on each scan, answered here so it
# sees every voucher and works on every tenant:
#   * a purchase may not take a serial the system already has, under any
#     product: one on any other live voucher -- bought, sold, returned or
#     settled -- or listed in stock. A serial is one unit, bought once, and
#     one that went out on a sale is not bought in again, even if the system
#     never saw it bought (legacy only refused one still in stock, its "Code
#     Already in Database");
#   * a sale takes only a serial in stock under its product: one it sold
#     that has not come back into stock is refused as already sold, one of
#     another product (on a voucher, or listed in stock, under another
#     product and never under this one) as that product's, and one the
#     product never had in stock -- never bought, or mistyped -- as not in
#     stock (NOT_IN_STOCK). Selling a serial the system never saw left the
#     unit that really went out still "in stock", one serial more than the
#     stock, for good;
#   * a sale return, or a customer-side Damage / Settlement, takes back only a
#     serial its product was sold with, as often as it was sold: one already
#     back is not taken back again;
#   * a purchase return, or a supplier-side Damage / Settlement, sends back
#     only a serial of its product in stock.
#
# Legacy read stock from products.warranty_list, which only MobileShop keeps
# reconciled (VoucherPersistence#reconcile_serial_lists, from .stock_list
# below); elsewhere it is typed in by hand, or empty. So stock is counted here
# from the warranty rows, per product: in on a purchase/inward or a sale
# return, out on a sale/outward, a purchase return or a supplier-side Damage /
# Settlement. A customer-side one moves no stock (SettlementItem writes the
# goods off), so its serial only stops being out with the customer.
# warranty_list still counts as in stock, but only for a serial no purchase
# brought in (#stocked?): a list not rebuilt since a sale does not offer the
# sold serial again. Archived vouchers drop out
# (acts_as_paranoid), and so does the voucher being edited: its serials are
# the ones the form is saving.
#
# With two or more branches (Branch) a serial is in stock in a branch: each
# voucher counts in its own branch (NULL = the main branch, warranty_list
# too), and a stock transfer (StockTransferItem's serials) takes it out of one
# branch and into another. Given branch_id:, "in stock" means in that branch:
# a sale, a purchase return or a supplier damage takes only serials there,
# and one in stock in another branch is refused naming it (#in_other_branch).
# Without branch_id the counts are the whole company's, as before.
class SerialStock
  # Voucher key on product_warranties => the live vouchers it counts.
  LIVE = { purchase_id: -> { Purchase.where(kind: %w[Purchase InWard]) },
           sale_return_id: -> { SaleReturn.all },
           sale_id: -> { Sale.where(kind: %w[Sale OutWard]) },
           purchase_return_id: -> { PurchaseReturn.all },
           settlement_id: -> { Settlement.all },
           serial_adjustment_id: -> { SerialAdjustment.all } }.freeze
  # What each counted voucher does to a serial's stock. A Damage / Settlement
  # counts under its direction: sale_settlement or purchase_settlement; a
  # stock-take's adjustment under its kind: opening_stock (in) or write_off
  # (out).
  IN  = %i[purchase_id sale_return_id opening_stock].freeze
  OUT = %i[sale_id purchase_return_id purchase_settlement write_off].freeze
  VOUCHER_KEYS = { 'Purchase' => :purchase_id, 'Sale' => :sale_id, 'SaleReturn' => :sale_return_id,
                   'PurchaseReturn' => :purchase_return_id, 'Settlement' => :settlement_id,
                   'SerialAdjustment' => :serial_adjustment_id }.freeze
  ADJUSTMENT_SOURCES = { 'WriteOff' => :write_off, 'OpeningStock' => :opening_stock }.freeze
  # Up to this many serials only the rows mentioning one are read, a LIKE
  # each; past it (a generated range) every row is.
  LIKE_LIMIT = 100
  # What a sale's serial the product never had in stock is refused under.
  NOT_IN_STOCK = 'Not in stock — check the serial'

  # What a serial in stock in another branch is refused under.
  OTHER_BRANCH = 'In stock in another branch — transfer it first'
  # The same on a stock transfer, which moves it out of its From branch.
  OTHER_FROM_BRANCH = 'In stock in another branch, not the From one'

  # The serials a voucher on this side may not take.
  def self.taken(serials, side:, product_id: nil, voucher_type: nil, voucher_id: nil, branch_id: nil)
    new(serials, voucher_type: voucher_type, voucher_id: voucher_id, branch_id: branch_id).taken_on(side, product_id)
  end

  # The same, as the errors to show: the serials refused, under `refused`;
  # on a sale, refused under it only those it sold, then those it never had
  # in stock (NOT_IN_STOCK) and those of another product, each naming the
  # product it belongs to ("ABC123 belongs to Product A, not Product B").
  def self.refusals(serials, side:, refused:, product_id: nil, voucher_type: nil, voucher_id: nil, branch_id: nil)
    stock = new(serials, voucher_type: voucher_type, voucher_id: voucher_id, branch_id: branch_id)
    taken = stock.taken_on(side, product_id)
    named = NAMED_SIDES.include?(side.to_s)
    foreign = named ? stock.elsewhere(product_id) : {}
    errors = []
    plain = taken - foreign.keys
    away = STOCK_SIDES.include?(side.to_s) ? stock.in_other_branch(product_id).slice(*plain) : {}
    plain -= away.keys
    unseen = named ? plain - stock.sold(product_id) : []
    plain -= unseen
    errors << "#{refused}: #{plain.join(', ')}" if plain.any?
    errors << "#{NOT_IN_STOCK}: #{unseen.join(', ')}" if unseen.any?
    other_branch = side.to_s == 'stock_transfer' ? OTHER_FROM_BRANCH : OTHER_BRANCH
    away.group_by { |_, ids| ids }.each do |ids, pairs|
      errors << "#{other_branch} (#{ids.filter_map { |id| Branch.title_for(id) }.join(' / ')}): #{pairs.map(&:first).join(', ')}"
    end
    return errors if foreign.empty?

    titles = Product.unscoped.where(id: foreign.values.flatten | [product_id.to_i]).pluck(:id, :title).to_h
    foreign.group_by { |_, owners| owners }.each do |owners, pairs|
      serials_named = pairs.map(&:first)
      errors << "#{serials_named.join(', ')} #{serials_named.one? ? 'belongs' : 'belong'} to " \
                "#{owners.filter_map { |id| titles[id] }.join(' / ')}, not #{titles[product_id.to_i]}"
    end
    errors
  end

  # Every serial in stock under a product, the latest in first: what
  # MobileShop keeps in products.warranty_list. Each as it was first entered
  # (on the purchase, normally) -- compared case-blind, but not shown that way.
  def self.stock_list(product_id)
    new([]).stock_list(product_id)
  end

  # A product's warranty_list less the serials its vouchers say went out
  # (see #listed_in_stock).
  def self.listed_in_stock(product, branch_id: nil)
    new([], branch_id: branch_id).listed_in_stock(product)
  end

  # The serials of a product a return on +side+ may take, as first entered
  # and in that order: for a purchase return those in stock (never one sold
  # since), for a sale return those out with a customer. Narrowed to the
  # invoice the return is made from (source_id), or else to the party: those
  # whose latest purchase -- or sale -- was that invoice, or from -- or to --
  # that party. A sale return naming neither gets nil: every serial ever sold
  # is too many to list. The return being edited drops out, so its own
  # serials are listed again.
  def self.returnable(side, product_id, source_id: nil, party_id: nil, voucher_type: nil, voucher_id: nil, branch_id: nil)
    new([], voucher_type: voucher_type, voucher_id: voucher_id, branch_id: branch_id)
      .returnable(side, product_id, source_id: source_id, party_id: party_id)
  end

  # The sides that take a serial out of stock: held to the branch's.
  STOCK_SIDES = %w[sale purchase_return purchase_settlement stock_transfer].freeze
  # The sides whose refusals name a serial of another product, and one never
  # in stock, apart from the rest.
  NAMED_SIDES = %w[sale stock_transfer].freeze

  # A Serials box's check, for the forms (products/serial_check,
  # stock_transfers/serial_check): the serials refused on +side+ (taken); of
  # those, on a NAMED_SIDES side, the ones of another product (owners:
  # { serial => product titles }) and the ones never in stock (unseen); with
  # a branch, the ones in stock in another (branches: { serial => branch
  # titles }).
  def check(side, product_id)
    away = in_other_branch(product_id).transform_values { |ids| ids.filter_map { |id| Branch.title_for(id) }.join(' / ') }
    owners = {}
    never = []
    if NAMED_SIDES.include?(side.to_s) && product_id.present?
      found = elsewhere(product_id)
      titles = Product.unscoped.where(id: found.values.flatten.uniq).pluck(:id, :title).to_h
      owners = found.transform_values { |ids| ids.filter_map { |id| titles[id] }.join(' / ') }
      # One in stock in another branch was in stock: not "never".
      never = unseen(product_id) - away.keys
    end
    { taken: taken_on(side, product_id), owners: owners, unseen: never, branches: away }
  end

  # A sale, like a purchase return, takes only what is in stock under its
  # product; #refusals says why each one is not.
  def taken_on(side, product_id)
    case side.to_s
    when 'sale', 'purchase_return', 'purchase_settlement', 'stock_transfer' then not_in_stock(product_id)
    when 'sale_return', 'sale_settlement' then not_sold(product_id)
    else purchased
    end
  end

  def initialize(serials, voucher_type: nil, voucher_id: nil, branch_id: nil)
    @serials = Array(serials).map { |s| s.to_s.strip.upcase }.reject(&:blank?).uniq
    @own_key = VOUCHER_KEYS[voucher_type.to_s] if voucher_id.present?
    @own_key = nil unless columns.include?(@own_key)
    @own_id = voucher_id.to_i
    # A stock transfer being edited: its own serials are the ones it is saving.
    @own_transfer_id = voucher_id.to_i if voucher_type.to_s == 'StockTransfer' && voucher_id.present?
    # Counted per branch only with two or more; @branch is BranchStock's id
    # (nil = the main branch).
    @branch_mode = branch_id.present? && Branch.multiple?
    @branch = Branch.stored_id(branch_id) if @branch_mode
  end

  # Already in the system, under any product: on another live voucher of any
  # kind (archived ones drop out), or listed in stock (warranty_list).
  def purchased
    return [] if @serials.empty?

    listed = listed_serials(Product.all)
    @serials.select { |s| counts.key?(s) || listed.include?(s) }
  end

  # Sold (or sent back) under this product and not back in stock: a sale's
  # "already sold".
  def sold(product_id)
    return [] if @serials.empty? || product_id.blank?

    not_in_stock(product_id).select do |s|
      c = counts.dig(s, product_id.to_i)
      c && c[:out].positive?
    end
  end

  # Not in stock under this product, never gone out under it, and no other
  # product's: never bought, or mistyped -- a sale's NOT_IN_STOCK.
  def unseen(product_id)
    return [] if @serials.empty? || product_id.blank?

    not_in_stock(product_id) - sold(product_id) - elsewhere(product_id).keys
  end

  # The serials asked about that belong to other products and not to this
  # one: { SERIAL => [product ids] }. A serial belongs to every product it
  # has been on a live voucher under -- bought, sold, returned or settled --
  # and any product that lists it in stock (warranty_list). One that belongs
  # to none -- never seen -- is not here, so any product may still sell it.
  def elsewhere(product_id)
    return {} if @serials.empty? || product_id.blank?

    pid = product_id.to_i
    @serials.each_with_object({}) do |s, out|
      owned = owners.fetch(s, nil)
      out[s] = owned.to_a.sort if owned && !owned.include?(pid)
    end
  end

  # Not out with a customer under this product: never sold with it, or taken
  # back -- on a sale return or a customer-side Damage / Settlement -- as often
  # as it was sold. Customer-side vouchers alone, as a unit back from a
  # customer may since have gone back to its supplier.
  def not_sold(product_id)
    return [] if @serials.empty? || product_id.blank?

    @serials.reject do |s|
      c = counts.dig(s, product_id.to_i)
      c && c[:sale_id] > c[:sale_return_id] + c[:sale_settlement]
    end
  end

  # Not in stock in this branch but in stock in another: { SERIAL => [public
  # branch ids] }. Empty without a branch.
  def in_other_branch(product_id)
    return {} if @serials.empty? || product_id.blank? || !@branch_mode

    @serials.each_with_object({}) do |s, out|
      c = counts.dig(s, product_id.to_i)
      held = c[:at] if c&.key?(:at)
      next unless held && held.fetch(@branch, 0) <= 0

      # The main branch's key is nil: `any?` would not see it.
      others = held.select { |branch, n| branch != @branch && n.positive? }.keys
      out[s] = others.map { |branch| Branch.public_id(branch) } unless others.empty?
    end
  end

  # Not in stock under this product, so not there to sell or send back.
  def not_in_stock(product_id)
    return [] if @serials.empty? || product_id.blank?

    listed = listed_serials(Product.where(id: product_id))
    @serials.reject { |s| stocked?(counts.dig(s, product_id.to_i), listed.include?(s)) }
  end

  # The serials of a product's warranty_list still in stock: the sale's
  # serial picker. MobileShop rebuilds the list from the vouchers only when
  # one of the product's is saved, so a list not touched since can still hold
  # serials sold since. Only the product's own rows are read.
  def listed_in_stock(product)
    list = product.warranty_list.to_s.split(/\r?\n/).map(&:strip).reject(&:blank?).uniq
    return list if list.empty?

    counted = tally(ProductWarranty.where(product_id: product.id).pluck(:product_id, :serial, *columns))
    move_transfers(counted, product_id: product.id)
    list.select { |s| stocked?(counted.dig(s.upcase, product.id), true) }
  end

  def stock_list(product_id)
    return [] if product_id.blank?

    rows = ProductWarranty.where(product_id: product_id).order(:id).pluck(:product_id, :serial, *columns)
    entered = {}
    tally(rows, entered: entered).filter_map do |serial, by_product|
      entered[serial] if by_product.values.any? { |c| c[:in] > c[:out] }
    end.reverse
  end

  def returnable(side, product_id, source_id: nil, party_id: nil)
    # A customer's damage takes back serials as a sale return does; a
    # supplier's sends back ones in stock, as a purchase return does.
    sale = %w[sale_return sale_settlement].include?(side.to_s)
    return if sale && source_id.blank? && party_id.blank?

    key = sale ? :sale_id : :purchase_id
    at = columns.index(key)
    return [] if product_id.blank? || at.nil?

    rows = except_own(ProductWarranty.where(product_id: product_id)).order(:id).pluck(:product_id, :serial, *columns)
    entered = {}
    counted = tally(rows, entered: entered)
    move_transfers(counted, product_id: product_id) unless sale
    latest = latest_vouchers(rows, key, at)
    from = if source_id.present? then Set[source_id.to_i]
           elsif party_id.present? then LIVE[key].call.where(id: latest.values.uniq, sys_user_id: party_id).pluck(:id).to_set
           end

    pid = product_id.to_i
    counted.filter_map do |serial, by_product|
      c = by_product[pid] or next
      held = sale ? c[:sale_id] > c[:sale_return_id] + c[:sale_settlement] : stocked?(c, false)
      entered[serial] if held && (from.nil? || from.include?(latest[serial]))
    end
  end

  private

  # { SERIAL => Set[product ids] } the serials asked about belong to: every
  # product they were on a live voucher under, or are listed under.
  def owners
    @owners ||= begin
      out = {}
      counts.each do |serial, by_product|
        by_product.each_key { |product_id| (out[serial] ||= Set.new) << product_id }
      end
      wanted = @serials.to_set
      like_any(Product.where.not(warranty_list: [nil, '']), :warranty_list).pluck(:id, :warranty_list).each do |id, list|
        serial_set([list]).each { |s| (out[s] ||= Set.new) << id if wanted.include?(s) }
      end
      out
    end
  end

  # The voucher keys this tenant's product_warranties has (tenant schemas
  # differ), in LIVE's order -- the order warranty rows are plucked in.
  def columns
    @columns ||= begin
      present = ProductWarranty.connection.schema_cache.columns_hash(ProductWarranty.table_name).keys
      LIVE.keys.select { |key| present.include?(key.to_s) }
    end
  end

  # { SERIAL => { product_id => { in:, out:, <source> => n } } } for the serials
  # asked about; a count not there reads as 0.
  def counts
    @counts ||= move_transfers(tally(warranty_rows, @serials.to_set), @serials.to_set)
  end

  # The same, over the given warranty rows, in the order their serials first
  # appear; only the wanted serials when given. entered, when given, collects
  # each serial as first written ({ SERIAL => "Serial" }). A serial typed
  # twice in one box is one unit, as its serial_numbers rows are
  # (WarrantySerials.serial_lines).
  #
  # With branches, :at holds { branch => units in stock there } too (BranchStock
  # ids, nil = the main branch): in or out in the voucher's branch.
  def tally(rows, wanted = nil, entered: nil)
    live = live_sources(rows)
    branches = live_branches(rows)
    rows.each_with_object({}) do |(product_id, serial, *ids), out|
      key, column, id = source_of(ids, live)
      next unless key

      WarrantySerials.serial_lines(serial).each do |line|
        s = line.upcase
        next if wanted && !wanted.include?(s)

        entered[s] ||= line if entered

        c = (out[s] ||= {})[product_id] ||= Hash.new(0)
        c[:in] += 1 if IN.include?(key)
        c[:out] += 1 if OUT.include?(key)
        c[key] += 1
        next unless @branch_mode && (IN.include?(key) || OUT.include?(key))

        at = c.fetch(:at) { c[:at] = Hash.new(0) }
        at[branches.dig(column, id)] += IN.include?(key) ? 1 : -1
      end
    end
  end

  # Stock transfers move a serial between branches: out of one, into the
  # other, the company's counts unchanged. Only the transfers' lines, never
  # product_warranties: a transfer is not a purchase or a sale, so it stays off
  # the warranty pages.
  def move_transfers(counted, wanted = nil, product_id: nil)
    return counted unless @branch_mode && StockTransferItem.table_exists?

    scope = StockTransferItem.joins(:stock_transfer).where.not(serial: [nil, ''])
    scope = scope.where(product_id: product_id) if product_id
    scope = scope.where.not(stock_transfer_id: @own_transfer_id) if @own_transfer_id
    scope = like_any(scope, 'stock_transfer_items.serial') if wanted
    scope.pluck(:product_id, :serial, 'stock_transfers.from_branch_id', 'stock_transfers.to_branch_id')
         .each do |item_product_id, serial, from, to|
      WarrantySerials.serial_lines(serial).each do |line|
        s = line.upcase
        next if wanted && !wanted.include?(s)

        c = (counted[s] ||= {})[item_product_id] ||= Hash.new(0)
        at = c.fetch(:at) { c[:at] = Hash.new(0) }
        at[Branch.stored_id(from)] -= 1
        at[Branch.stored_id(to)] += 1
      end
    end
    counted
  end

  def warranty_rows
    @warranty_rows ||= except_own(like_any(ProductWarranty.all, :serial)).pluck(:product_id, :serial, *columns)
  end

  # Without the voucher being edited: its serials are the ones the form is saving.
  def except_own(scope)
    return scope unless @own_key

    column = ProductWarranty.arel_table[@own_key]
    scope.where(column.eq(nil).or(column.not_eq(@own_id)))
  end

  # { SERIAL => id of the latest live voucher under +key+ it was on }, rows
  # in entry order; +at+ is the key's place among the row's voucher ids.
  def latest_vouchers(rows, key, at)
    live = live_sources(rows)[key]
    rows.each_with_object({}) do |(_, serial, *ids), out|
      id = ids[at]
      next unless id && live[id]

      serial.to_s.split(/\r?\n/).each do |line|
        s = line.strip.upcase
        out[s] = id unless s.empty?
      end
    end
  end

  # Per voucher key, { live voucher id => the source it counts as }: the key
  # itself, a Damage / Settlement's direction, or a stock-take adjustment's
  # kind.
  def live_sources(rows)
    @live_sources ||= {}
    @live_sources[rows.object_id] ||= columns.each_with_index.to_h do |key, i|
      ids = rows.map { |row| row[2 + i] }.compact.uniq
      live = ids.empty? ? LIVE[key].call.none : LIVE[key].call.where(id: ids)
      sources = if key == :settlement_id
                  live.pluck(:id, :direction).to_h { |id, direction| [id, :"#{direction}_settlement"] }
                elsif key == :serial_adjustment_id
                  live.pluck(:id, :kind).to_h { |id, kind| [id, ADJUSTMENT_SOURCES[kind]] }.compact
                else
                  live.pluck(:id).index_with(key)
                end
      [key, sources]
    end
  end

  # What a warranty row counts as: the first voucher key that names a live
  # voucher of a counted kind.
  def source(ids, live)
    source_of(ids, live).first
  end

  # The same, with the voucher key and id it was found under.
  def source_of(ids, live)
    columns.zip(ids).each do |key, id|
      found = id && live[key][id]
      return [found, key, id] if found
    end
    nil
  end

  # Per voucher key, { live voucher id => its branch (BranchStock id, nil =
  # main) }; empty without branches.
  def live_branches(rows)
    return Hash.new { |h, k| h[k] = {} } unless @branch_mode

    @live_branches ||= {}
    @live_branches[rows.object_id] ||= columns.each_with_index.to_h do |key, i|
      ids = rows.map { |row| row[2 + i] }.compact.uniq
      klass = LIVE[key].call
      found = ids.any? && klass.klass.column_names.include?('branch_id') ? klass.where(id: ids).pluck(:id, :branch_id) : []
      [key, found.to_h { |id, branch_id| [id, Branch.stored_id(branch_id)] }]
    end
  end

  # In stock under a product, given its counts there (c, nil when no voucher
  # of it names the serial) and whether its warranty_list holds the serial:
  # in more often than out. The list counts as a unit in only when no
  # purchase brought the serial in under the product -- stock typed into the
  # list by hand. Once one did, the vouchers say: a list that still holds a
  # serial sold since does not put it back in stock.
  #
  # With a branch: in more often than out in that branch, a stock transfer
  # counting; the list stands for the main branch's stock.
  def stocked?(c, listed)
    return listed && @branch.nil? if c.nil? && @branch_mode
    return listed unless c

    bonus = listed && c[:purchase_id].zero? ? 1 : 0
    return c[:in] + bonus > c[:out] unless @branch_mode

    c.fetch(:at, {}).fetch(@branch, 0) + (@branch.nil? ? bonus : 0) > 0
  end

  # warranty_list serials, less the edited voucher's own: MobileShop's list
  # holds them once the voucher is saved.
  def listed_serials(products)
    lists = like_any(products.where.not(warranty_list: [nil, '']), :warranty_list).pluck(:warranty_list)
    serial_set(lists) - own_serials
  end

  def own_serials
    @own_serials ||= @own_key ? serial_set(ProductWarranty.where(@own_key => @own_id).pluck(:serial)) : Set.new
  end

  def serial_set(texts)
    texts.flat_map { |text| text.to_s.split(/\r?\n/) }.map { |s| s.strip.upcase }.reject(&:blank?).to_set
  end

  def like_any(scope, column)
    return scope if @serials.size > LIKE_LIMIT

    clauses = Array.new(@serials.size) { "#{column} LIKE ?" }.join(' OR ')
    scope.where(clauses, *@serials.map { |s| "%#{ActiveRecord::Base.sanitize_sql_like(s)}%" })
  end
end
