# frozen_string_literal: true

# Keeps serial_numbers -- one row per serial -- in step with the
# product_warranties rows the voucher forms save, and mirrors them into the
# page tables by the way each moved its serial (SerialNumber.movement_sql):
# warranties_in (Warranties In) and warranties_out (Warranties Out), each row
# linked back by serial_number_id (WarrantySerial).
# A warranty row is one product on one voucher, its serials one per line in a
# text box (a purchase of 700 units is one row).
#
# Each serial row carries what the pages filter on, copied from its voucher:
# the side (purchase | sale), the voucher kind (serial_type), the voucher key,
# the party, the voucher date and the line's price (cost on the purchase side,
# sale price on the sale side).
#
#   WarrantySerials.sync(warranty)       one warranty row (ProductWarranty after_save)
#   WarrantySerials.sync_voucher(record) every row of a voucher, after the voucher
#                                        form saved it (VoucherPersistence): its date,
#                                        party and prices reach the rows too
#   WarrantySerials.rebuild              every warranty of this tenant, and orphans
#                                        removed (bin/rails warranty_serials:rebuild)
#
# A sync compares and writes only what changed, so row ids survive an edit and
# a repeated rebuild writes nothing. Pass write: false to only count.
#
# Tenant schemas differ: only the columns this tenant's tables have are
# written, read from the connection's schema cache (as VoucherLinked does), so
# a tenant not yet migrated keeps the columns it had, and one without the side
# tables only has serial_numbers kept.
module WarrantySerials
  # Voucher class => its key on product_warranties / serial_numbers.
  VOUCHER_KEYS = SerialStock::VOUCHER_KEYS.transform_values(&:to_s).freeze
  KEY_COLUMNS = VOUCHER_KEYS.values.freeze
  # A stock-take's adjustment is stock's own side: its write-offs leave stock
  # as a purchase return does, its opening stock comes in as a purchase does.
  PURCHASE_SIDE_CLASSES = %w[Purchase PurchaseReturn SerialAdjustment].freeze
  # Legacy purchase_sale_details.transaction_type values of the purchase side,
  # for a warranty that names its voucher only by purchase_sale_detail_id.
  PURCHASE_SIDE_TYPES = %w[Purchase PurchaseReturn InWard InwardReturn].freeze
  SHARED = (%i[product_id side serial_type] + KEY_COLUMNS + %i[sys_user_id voucher_date price]).freeze

  # Voucher associations on ProductWarranty and the line association each
  # voucher's line_items reads, for preloading a batch.
  PRELOADS = {
    purchase: :purchase_items, sale: :sale_items, sale_return: :sale_return_items,
    purchase_return: :purchase_return_items, settlement: :settlement_items,
    serial_adjustment: [] # no lines
  }.freeze

  BATCH = 500

  module_function

  # The serials of one text box: stripped, blanks dropped, each once (compared
  # case-blind, as SerialStock and the form compare them).
  def serial_lines(text)
    text.to_s.split(/\r?\n/).map(&:strip).reject(&:blank?).uniq(&:upcase)
  end

  # mirror: false leaves the side tables to the caller (rebuild mirrors a
  # batch at a time).
  def sync(warranty, voucher: warranty.voucher, existing: nil, write: true, mirror: true)
    columns = columns_present
    return blank_counts if columns.empty? || warranty.id.nil?

    # In SHARED order, which rebuild's preloaded rows are plucked in too.
    shared = shared_attributes(warranty, voucher).select { |col, _| columns.include?(col) }
    wanted = serial_lines(warranty.serial).index_by(&:upcase)
    existing ||= SerialNumber.where(product_warranty_id: warranty.id).pluck(:id, :title, *shared.keys)

    stale = []
    retitle = {}
    reshare = []
    kept = {}
    existing.each do |id, title, *values|
      key = title.to_s.strip.upcase
      if wanted.key?(key) && !kept.key?(key)
        kept[key] = true
        retitle[id] = wanted[key] if title != wanted[key]
        reshare << id unless same_values?(values, shared.values)
      else
        stale << id
      end
    end
    fresh = wanted.reject { |key, _| kept.key?(key) }.values

    if write
      SerialNumber.where(id: stale).delete_all if stale.any?
      now = Time.current
      if reshare.any?
        SerialNumber.where(id: reshare).update_all(shared.merge(columns.include?('updated_at') ? { updated_at: now } : {}))
      end
      retitle.each { |id, title| SerialNumber.where(id: id).update_all(title: title) }
      if fresh.any?
        stamp = { product_warranty_id: warranty.id, created_at: warranty.created_at || now, updated_at: now }
        SerialNumber.insert_all(fresh.map { |title| shared.merge(stamp).merge(title: title) })
      end
    end

    counts = { inserted: fresh.size, updated: (reshare | retitle.keys).size, deleted: stale.size }
    numbers = sync_phone_numbers(warranty, shared, write: write)
    counts[:updated] += numbers[:updated]
    return counts unless mirror

    add_counts(counts, mirror_side_tables([warranty.id] + numbers[:others], write: write))
  end

  # A phone's other numbers (Imei::UNIT_FIELDS: IMEI 2, serial, EID) on its
  # serial rows, in the serial_numbers columns of the same names.
  #
  # The row that brings the phone in (a purchase, or opening stock: stocked
  # kinds on the purchase side) holds them in unit_details. Its values go to
  # every row of the same phone, so the phone's sale and returns carry them
  # too and any of them finds it. Any other row takes the values from the
  # latest stocked row of its phone.
  #
  # Returns { updated: rows changed, others: warranty ids of other vouchers
  # whose rows changed, for mirroring }.
  def sync_phone_numbers(warranty, shared, write: true)
    none = { updated: 0, others: [] }
    cols = Imei::UNIT_FIELDS.keys & columns_present
    return none if cols.empty? || !warranty.product_id
    return none unless Product.column_names.include?('serial_kind') &&
                       Product.unscoped.where(id: warranty.product_id, serial_kind: 'imei').exists?

    titles = serial_lines(warranty.serial).map(&:upcase)
    return none if titles.empty?

    stocked = shared['side'] == 'purchase' && SerialNumber::STOCKED_KINDS.include?(shared['serial_type'].to_s)
    want = if stocked
             map = warranty.unit_detail_map
             titles.to_h { |t| [t, cols.map { |c| map.dig(t, c) }] }
           else
             latest_phone_numbers(warranty.product_id, titles, cols)
           end

    rows = SerialNumber.where(product_id: warranty.product_id, title: titles)
    rows = rows.where(product_warranty_id: warranty.id) unless stocked
    blank = Array.new(cols.size)
    changed = rows.pluck(:id, :title, :product_warranty_id, *cols).select do |_, title, _, *have|
      have.map { |v| v.to_s.upcase } != (want[title.to_s.upcase] || blank).map(&:to_s)
    end
    if write
      changed.group_by { |_, title, _, *| want[title.to_s.upcase] || blank }.each do |values, list|
        SerialNumber.where(id: list.map(&:first)).update_all(cols.zip(values).to_h)
      end
    end

    others = changed.map { |row| row[2] }.compact.uniq - [warranty.id]
    { updated: changed.size, others: others }
  end

  # { TITLE => [values of +cols+] } from the latest stocked row of each phone.
  def latest_phone_numbers(product_id, titles, cols)
    SerialNumber.where(product_id: product_id, title: titles, side: 'purchase',
                       serial_type: SerialNumber::STOCKED_KINDS)
                .order(:voucher_date, :id)
                .pluck(:title, *cols)
                .each_with_object({}) { |(title, *values), out| out[title.upcase] = values }
  end

  def sync_voucher(record, write: true)
    return blank_counts unless record.respond_to?(:product_warranties)

    record.product_warranties.reload.each_with_object(blank_counts) do |warranty, totals|
      add_counts(totals, sync(warranty, voucher: record, write: write))
    end
  end

  # Every warranty of this tenant, in batches with their vouchers, lines and
  # serial rows preloaded; then serial rows whose warranty is gone. write:
  # false counts what a rebuild would change (verify).
  def rebuild(scope = ProductWarranty.all, write: true, out: nil)
    totals = blank_counts.merge(warranties: 0, orphans: 0, side_orphans: 0)
    return totals if columns_present.empty? || !ProductWarranty.table_exists?

    associations = PRELOADS.select { |assoc, _| ProductWarranty.reflect_on_association(assoc) && key_present?(assoc) }
    shared_cols = SHARED.map(&:to_s) & columns_present

    scope.in_batches(of: BATCH) do |batch|
      warranties = batch.preload(associations.to_a.map { |assoc, lines| { assoc => lines } }).to_a
      rows = SerialNumber.where(product_warranty_id: warranties.map(&:id))
                         .pluck(:product_warranty_id, :id, :title, *shared_cols)
                         .group_by(&:first)
      # One commit per batch rather than per statement: the first rebuild of a
      # tenant rewrites nearly every row.
      SerialNumber.transaction do
        warranties.each do |warranty|
          existing = rows.fetch(warranty.id, []).map { |row| row.drop(1) }
          add_counts(totals, sync(warranty, existing: existing, write: write, mirror: false))
          totals[:warranties] += 1
        end
        add_counts(totals, mirror_side_tables(warranties.map(&:id), write: write))
      end
      out&.print('.')
    end
    out&.puts

    orphans = orphan_rows
    totals[:orphans] = orphans.count
    orphans.delete_all if write && totals[:orphans].positive?
    totals[:side_orphans] = side_orphans(write: write)
    totals
  end

  def orphan_rows
    SerialNumber.where(product_warranty_id: nil)
                .or(SerialNumber.where.not(product_warranty_id: ProductWarranty.select(:id)))
  end

  # ---- Warranties In / Out ---------------------------------------------

  # The side tables this tenant has (migrated: with serial_number_id).
  def side_tables
    WarrantySerial.models.select { |model| columns_present(model).include?('serial_number_id') }
  end

  # What a side row copies from its serial_numbers row: the columns both have.
  def mirror_columns(model)
    (columns_present(model) & columns_present) - %w[id serial_number_id side]
  end

  # Brings each side table into line with serial_numbers for these
  # warranties: it holds exactly the serial_numbers rows of its movement, each
  # linked by serial_number_id, with the same values. Returns
  # { side_rows: changed }.
  def mirror_side_tables(warranty_ids, write: true)
    ids = Array(warranty_ids).compact.map(&:to_i).uniq
    return { side_rows: 0 } if ids.empty? || columns_present.empty?

    conn = SerialNumber.connection
    sn = SerialNumber.quoted_table_name
    within = "IN (#{ids.join(', ')})"
    changed = side_tables.sum do |model|
      t = model.quoted_table_name
      cols = mirror_columns(model).map { |c| conn.quote_column_name(c) }
      next 0 if cols.empty?

      moved = "(#{SerialNumber.movement_sql('s')}) = #{conn.quote(model.movement)}"
      linked = "s.id = w.serial_number_id AND #{moved}"
      ours = "w.product_warranty_id #{within}"
      # Gone from serial_numbers, or now moving the other way.
      gone = "FROM #{t} w WHERE #{ours} AND NOT EXISTS (SELECT 1 FROM #{sn} s WHERE #{linked})"
      # Linked, with a value that differs (<=> matches NULL to NULL).
      joined = "#{t} w JOIN #{sn} s ON #{linked}"
      differs = "WHERE #{ours} AND NOT (#{cols.map { |c| "w.#{c} <=> s.#{c}" }.join(' AND ')})"
      # A serial_numbers row of the side with no side row yet.
      missing = "FROM #{sn} s WHERE s.product_warranty_id #{within} AND #{moved} " \
                "AND NOT EXISTS (SELECT 1 FROM #{t} w WHERE w.serial_number_id = s.id)"
      if write
        set = cols.map { |c| "w.#{c} = s.#{c}" }.join(', ')
        conn.exec_delete("DELETE w #{gone}") +
          conn.exec_update("UPDATE #{joined} SET #{set} #{differs}") +
          conn.exec_update("INSERT INTO #{t} (serial_number_id, #{cols.join(', ')}) " \
                           "SELECT s.id, #{cols.map { |c| "s.#{c}" }.join(', ')} #{missing}")
      else
        ["SELECT COUNT(*) #{gone}", "SELECT COUNT(*) FROM #{joined} #{differs}", "SELECT COUNT(*) #{missing}"]
          .sum { |sql| conn.select_value(sql).to_i }
      end
    end
    { side_rows: changed }
  end

  # Side rows with no serial_numbers row of their movement behind them (a
  # warranty gone or archived); removed when writing. Returns how many.
  def side_orphans(write: true)
    conn = SerialNumber.connection
    sn = SerialNumber.quoted_table_name
    side_tables.sum do |model|
      t = model.quoted_table_name
      from = "FROM #{t} w WHERE NOT EXISTS (SELECT 1 FROM #{sn} s WHERE s.id = w.serial_number_id " \
             "AND (#{SerialNumber.movement_sql('s')}) = #{conn.quote(model.movement)})"
      n = conn.select_value("SELECT COUNT(*) #{from}").to_i
      conn.exec_delete("DELETE w #{from}") if write && n.positive?
      n
    end
  end

  # ---- shared attributes -----------------------------------------------

  # side, kind, voucher key, party, date and price for every serial of the row.
  def shared_attributes(warranty, voucher)
    attrs = { product_id: warranty.product_id, side: side_of(warranty, voucher),
              serial_type: voucher&.kind&.to_s.presence || legacy_type(warranty) }
    KEY_COLUMNS.each { |key| attrs[key.to_sym] = nil }
    if voucher && (key = VOUCHER_KEYS[voucher.class.name])
      attrs[key.to_sym] = voucher.id
    else
      KEY_COLUMNS.each { |key| attrs[key.to_sym] = warranty[key] if warranty.has_attribute?(key) }
    end
    attrs[:sys_user_id] = voucher&.sys_user_id
    attrs[:voucher_date] = (voucher&.created_at || warranty.created_at)&.change(usec: 0)
    attrs[:price] = price_for(voucher, warranty.product_id, attrs[:side])
    attrs.transform_keys(&:to_s)
  end

  def side_of(warranty, voucher)
    return voucher.direction.to_s if voucher.is_a?(Settlement)
    return PURCHASE_SIDE_CLASSES.include?(voucher.class.name) ? 'purchase' : 'sale' if voucher

    if %w[purchase_id purchase_return_id].any? { |k| warranty.has_attribute?(k) && warranty[k].present? }
      'purchase'
    elsif %w[sale_id sale_return_id].any? { |k| warranty.has_attribute?(k) && warranty[k].present? }
      'sale'
    elsif (type = legacy_type(warranty))
      PURCHASE_SIDE_TYPES.include?(type) ? 'purchase' : 'sale'
    end
  end

  # The first line of the product on the voucher: its cost on the purchase
  # side, its sale price on the sale side.
  def price_for(voucher, product_id, side)
    return unless voucher.respond_to?(:line_items) && product_id

    line = voucher.line_items.detect { |l| l.product_id == product_id && !l.marked_for_destruction? }
    value = line && (side == 'purchase' ? line.cost_price : line.sale_price)
    value.nil? ? nil : BigDecimal(value.to_s).round(2)
  end

  def legacy_type(warranty)
    return unless warranty.has_attribute?('purchase_sale_detail_id') && warranty.purchase_sale_detail_id.present?

    warranty.purchase_sale_detail&.transaction_type.presence
  end

  # A table's columns (serial_numbers by default), empty when this tenant has
  # no such table.
  def columns_present(model = SerialNumber)
    cache = model.connection.schema_cache
    return [] unless cache.data_source_exists?(model.table_name)

    cache.columns_hash(model.table_name).keys
  end

  def key_present?(association)
    key = "#{association}_id"
    ProductWarranty.connection.schema_cache.columns_hash(ProductWarranty.table_name).key?(key)
  end

  def same_values?(have, want)
    have.zip(want).all? do |a, b|
      if a.is_a?(Numeric) || b.is_a?(Numeric)
        a.nil? == b.nil? && (a.nil? || BigDecimal(a.to_s) == BigDecimal(b.to_s))
      elsif a.respond_to?(:to_time) && b.respond_to?(:to_time) && !a.is_a?(String)
        a.to_time.to_i == b.to_time.to_i
      else
        a.to_s == b.to_s && a.nil? == b.nil?
      end
    end
  end

  def blank_counts
    { inserted: 0, updated: 0, deleted: 0, side_rows: 0 }
  end

  def add_counts(totals, counts)
    counts.each { |k, v| totals[k] = totals.fetch(k, 0) + v }
    totals
  end
end
