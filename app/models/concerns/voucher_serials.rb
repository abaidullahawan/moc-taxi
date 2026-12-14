# frozen_string_literal: true

# Serials on a voucher that moves stock tracked by serial number (a product's
# with_serial): one serial per unit its lines carry, each entered once, and
# each one SerialStock allows on this side — a purchase may not take a serial
# another purchase took, a sale one already sold, a sale return takes back
# only one that was sold, a purchase return sends back only one in stock. A Damage / Settlement checks as
# its direction's return (Settlement#serial_check_side).
#
# The voucher's form sets require_serials on create/update, so nothing else
# that saves an older voucher is held up by serials it never had. The form
# checks the same as they are entered (billing_totals.js, tidySerials and
# trackedSerialsComplete); this is the rule for a request that skipped it.
#
#   include VoucherSerials
#   serials_checked_as 'purchase_return', refused: 'Serial not in stock'
module VoucherSerials
  extend ActiveSupport::Concern

  included do
    attr_accessor :require_serials
    class_attribute :serial_side, :serial_refused_message, instance_writer: false

    before_validation :resolve_phone_numbers, if: :require_serials
    validate :serials_cover_tracked_products, if: :require_serials
    validate :serials_on_lines, if: :require_serials
    validate :serials_allowed, if: :require_serials
    validate :imeis_valid, if: :require_serials
  end

  class_methods do
    # side: SerialStock.taken's side. refused: the error a serial it turns
    # down is listed under.
    def serials_checked_as(side, refused:)
      self.serial_side = side
      self.serial_refused_message = refused
    end
  end

  # The side SerialStock checks this voucher's serials as, and what a refused
  # one is listed under. Per record, so a voucher whose side depends on its own
  # fields (a Damage / Settlement's direction) can say so.
  def serial_check_side
    serial_side
  end

  def serial_refused
    serial_refused_message
  end

  private

  def serial_rows
    product_warranties.reject(&:marked_for_destruction?)
  end

  def serials_of(row)
    row.serial.to_s.split(/\r?\n/).map { |s| s.strip.upcase }.reject(&:blank?)
  end

  # Entered once on the voucher, and allowed by SerialStock under the row's
  # product -- on a sale, a serial of that product (SerialStock.refusals names
  # the product one belongs to). Only serials new to the voucher are checked:
  # one it already holds under that product stays on an edit, so a voucher
  # saved before these rules (or with data entered elsewhere) can still be
  # edited.
  def serials_allowed
    by_product = Hash.new { |h, k| h[k] = [] }
    serial_rows.each { |row| by_product[row.product_id].concat(serials_of(row)) }
    serials = by_product.values.flatten
    return if serials.empty?

    twice = serials.tally.select { |_, n| n > 1 }.keys
    errors.add(:base, "Serial entered twice on this #{model_name.human.downcase}: #{twice.join(', ')}") if twice.any?

    # Moved to another branch: every serial is checked again, in that branch.
    moved = has_attribute?(:branch_id) && persisted? && will_save_change_to_branch_id?
    held = moved ? {} : held_serials
    branch = Branch.public_id(branch_id) if has_attribute?(:branch_id)
    by_product.each do |product_id, list|
      fresh = list.uniq - held.fetch(product_id, [])
      next if fresh.empty?

      SerialStock.refusals(fresh, side: serial_check_side, refused: serial_refused, product_id: product_id,
                                  voucher_type: self.class.name, voucher_id: id, branch_id: branch)
                 .each { |message| errors.add(:base, message) }
    end
  end

  # A phone (Product#imei?) may be scanned by any of its numbers. Everywhere
  # but the purchase that brings it in, an IMEI 2, serial or EID is swapped for
  # the unit's IMEI 1 before anything is checked, so stock, returns and
  # warranties see one unit.
  def resolve_phone_numbers
    return if serial_check_side.to_s == 'purchase'

    serial_rows.each do |row|
      next if row.product_id.blank?

      text, = Imei.resolve_text(row.serial, row.product_id)
      row.serial = text unless text == row.serial
    end
  end

  # On the purchase side, a phone's new IMEI 1s must be real IMEIs, and its
  # other numbers (IMEI 2, serial, EID) must not belong to another phone
  # already. Only serials new to the
  # voucher, as in serials_allowed, so an older voucher can still be edited.
  def imeis_valid
    return unless serial_check_side.to_s == 'purchase'

    rows = serial_rows.select(&:product_id)
    return if rows.empty?

    return unless Product.column_names.include?('serial_kind')

    imei_ids = Product.unscoped.where(id: rows.map(&:product_id).uniq, serial_kind: 'imei').pluck(:id).to_set
    return if imei_ids.empty?

    held = held_serials
    rows.select { |row| imei_ids.include?(row.product_id) }.each do |row|
      fresh = serials_of(row) - held.fetch(row.product_id, [])
      bad = fresh.filter_map { |s| Imei.problem(s) }
      errors.add(:base, "#{row.product&.title}: not an IMEI — #{bad.join('; ')}") if bad.any?

      # { NUMBER => the IMEI 1 it is entered for }
      owner = row.unit_detail_map.each_with_object({}) do |(first, fields), out|
        fields.each_value { |number| out[number] = first }
      end
      cols = Imei.columns
      next if owner.empty? || cols.empty?

      # A row of the same phone (its sale, a return) carries these numbers
      # too: only a row of another phone takes one.
      mine = row.persisted? ? [row.id] : []
      phone = SerialNumber.where(product_id: row.product_id).where.not(product_warranty_id: mine)
      taken = Imei.any_number(phone, owner.keys, ['title'] + cols).pluck(:title, *cols).flat_map do |title, *others|
        [title, *others].compact.map(&:upcase).select { |n| owner.key?(n) && owner[n] != title.to_s.upcase }
      end
      errors.add(:base, "#{row.product&.title}: already belongs to another phone — #{taken.uniq.join(', ')}") if taken.any?
    end
  end

  # { product_id => [SERIAL] } this voucher holds as saved.
  def held_serials
    return {} unless persisted?

    key = self.class.reflect_on_association(:product_warranties).foreign_key
    ProductWarranty.where(key => id).pluck(:product_id, :serial).each_with_object(Hash.new { |h, k| h[k] = [] }) do |(product_id, text), out|
      out[product_id].concat(text.to_s.split(/\r?\n/).map { |line| line.strip.upcase }.reject(&:blank?))
    end
  end

  # { product_id => units } the voucher's lines carry.
  def line_units
    line_items.reject(&:marked_for_destruction?).each_with_object(Hash.new(0.0)) do |line, wanted|
      wanted[line.product_id] += line.quantity.to_f if line.product_id
    end
  end

  # { product_id => serials } entered on the voucher.
  def entered_serials
    serial_rows.each_with_object(Hash.new(0)) { |row, entered| entered[row.product_id] += serials_of(row).size }
  end

  # Serials only for a product the lines carry, tracked or not: ones left
  # under a product whose line was removed, or changed to another product,
  # would count out of (or into) stock with no unit behind them.
  def serials_on_lines
    wanted = line_units
    stray = entered_serials.select { |id, n| id && n.positive? && wanted[id] <= 0 }
    return if stray.empty?

    noun = model_name.human.downcase
    Product.unscoped.where(id: stray.keys).pluck(:id, :title).each do |id, title|
      errors.add(:base, "#{title}: #{stray[id]} #{'serial'.pluralize(stray[id])} entered, but no line of this " \
                        "#{noun} carries it — take its serials out or add it to a line")
    end
  end

  def serials_cover_tracked_products
    wanted = line_units
    return if wanted.empty?

    entered = entered_serials

    Product.where(id: wanted.keys, with_serial: true).each do |product|
      want = wanted[product.id]
      next if want <= 0 || entered[product.id] == want

      count = want % 1 == 0 ? want.to_i : want
      noun = product.imei? ? 'IMEIs' : 'serials'
      errors.add(:base, "#{product.title}: #{entered[product.id]} of #{count} #{noun} entered, one per unit is needed")
    end
  end
end
