class ProductWarranty < ApplicationRecord
  include VoucherLinked
  # Archived and restored with its voucher (restore!(recursive: true)), so a
  # restored voucher keeps its serials. Its serial_numbers and Warranties In /
  # Out rows are deleted on archive (dependent: :delete_all below) and written
  # again on restore.
  acts_as_paranoid

  belongs_to :purchase_sale_detail, optional: true
  belongs_to :purchase, optional: true
  belongs_to :sale, optional: true
  belongs_to :sale_return, optional: true
  belongs_to :purchase_return, optional: true
  belongs_to :settlement, optional: true
  # Serials a stock-take wrote off or put in, with no invoice.
  belongs_to :serial_adjustment, optional: true
  belongs_to :product
  # One row per serial, kept by WarrantySerials (see there), and its mirror on
  # its side's page table: Warranties In or Warranties Out.
  has_many :serial_numbers, dependent: :delete_all
  has_many :warranties_in, class_name: 'WarrantyIn', dependent: :delete_all
  has_many :warranties_out, class_name: 'WarrantyOut', dependent: :delete_all

  after_save :sync_warranty_serials
  after_restore :sync_warranty_serials
  has_paper_trail ignore: [:updated_at]

  # The side a voucher key checks its serials as (SerialStock.taken), and what a
  # refused serial is listed under -- the rules the voucher forms apply
  # (VoucherSerials), for serials entered on the warranty pages' own form.
  SERIAL_CHECKS = {
    'purchase_id' => ['purchase', 'Serial already purchased or sold'],
    'sale_id' => ['sale', 'Serial already sold'],
    'sale_return_id' => ['sale_return', 'Serial not sold, or already returned'],
    'purchase_return_id' => ['purchase_return', 'Serial not in stock']
  }.freeze

  # Set by the Warranties In / Out form (WarrantySerialsController). A
  # voucher's nested save leaves it unset: the voucher checks its own rows.
  attr_accessor :check_serials
  before_validation :resolve_phone_numbers, if: :check_serials
  before_validation :tidy_unit_details
  validate :unit_details_valid
  validate :serials_allowed, if: :check_serials
  validate :serials_match_voucher, if: :check_serials

  # Returns the kind of voucher this warranty belongs to as a string,
  # regardless of which side stores it (legacy purchase_sale_detail vs new
  # split purchase / sale tables).
  def voucher_kind
    voucher&.kind || purchase_sale_detail&.transaction_type
  end

  # The serials in the box, one per line, each once.
  def serial_titles
    WarrantySerials.serial_lines(serial)
  end

  # { IMEI1 => { "imei_2" =>, "device_serial" =>, "eid" => } } entered with
  # this row (an IMEI product's purchase), {} on a tenant without the column.
  def unit_detail_map
    has_attribute?(:unit_details) ? Imei.details(unit_details) : {}
  end

  # The voucher key this row is entered against, nil for none.
  def voucher_key
    SERIAL_CHECKS.keys.find { |key| has_attribute?(key) && self[key].present? }
  end

  # Why the warranty pages may not remove this row, nil when they may: its
  # voucher would be left with fewer serials than the units of its product.
  def removal_refusal
    key = voucher_key
    return unless key && product_id

    serial_balance_problem(key, self[key], product_id, other_serial_count(key, self[key], product_id), adding: false)
  end

  private

  # The details hold only phones that are among this row's units, in the
  # box's order: a unit taken out of the box takes its numbers with it. A
  # number equal to the phone's own IMEI 1 is dropped. Not on a row that takes
  # stock out (a sale, a return): a phone's numbers are recorded where it
  # comes in.
  def tidy_unit_details
    return unless has_attribute?(:unit_details)

    map = Imei.details(unit_details)
    kept = serial_titles.map(&:upcase).each_with_object({}) do |first, out|
      fields = (map[first] || {}).reject { |_, value| value == first }
      out[first] = fields if fields.any?
    end
    text = Imei.details_text(kept)
    self.unit_details = text unless unit_details.to_s == text.to_s
  end

  # Each number is what its field says (an IMEI, an EID, a serial's shape),
  # belongs to one phone only, and is not one of the row's IMEI 1s.
  def unit_details_valid
    map = unit_detail_map
    return if map.empty?

    Imei::UNIT_FIELDS.each do |field, label|
      bad = map.values.filter_map { |fields| fields[field] && Imei.field_problem(field, fields[field]) }
      errors.add(:base, "#{label}: #{bad.join('; ')}") if bad.any?
    end
    numbers = map.values.flat_map(&:values)
    twice = numbers.tally.select { |_, n| n > 1 }.keys
    errors.add(:base, "Entered for two phones: #{twice.join(', ')}") if twice.any?
    clash = numbers & serial_titles.map(&:upcase)
    errors.add(:base, "Entered as both an IMEI 1 and another phone number: #{clash.join(', ')}") if clash.any?
  end

  # On the warranty pages' own form, a phone entered by its IMEI 2, serial or
  # EID on a sale or return side is the same unit as its IMEI 1
  # (Imei.resolve_text).
  def resolve_phone_numbers
    return if voucher_key.nil? || voucher_key == 'purchase_id' || product_id.blank?

    text, = Imei.resolve_text(serial, product_id)
    self.serial = text unless text == serial
  end

  # Serials stand one for each unit a voucher's lines carry, so the warranty
  # pages' form puts serials only on a product the voucher carries and, for a
  # product tracked by serial, leaves the voucher with exactly as many as its
  # units -- as VoucherSerials asks of the voucher forms. Serials added or
  # removed here alone moved the Remaining count away from the stock. A row
  # moved to another voucher or product is checked on the one it leaves too.
  def serials_match_voucher
    key = voucher_key
    return unless key && product_id

    mine = serial_titles.size
    problem = serial_balance_problem(key, self[key], product_id, other_serial_count(key, self[key], product_id) + mine)
    errors.add(:base, problem) if problem
    return unless persisted?

    old_key = SERIAL_CHECKS.keys.find { |k| attribute_in_database(k).present? }
    old = [old_key, old_key && attribute_in_database(old_key), product_id_in_database]
    return if old.any?(&:nil?) || old == [key, self[key], product_id]

    left = serial_balance_problem(*old, other_serial_count(*old), adding: false)
    errors.add(:base, left) if left
  end

  # Serials of +pid+ on voucher +key+ = +id+ in its other rows.
  def other_serial_count(key, id, pid)
    ProductWarranty.where(key => id, product_id: pid).where.not(id: id_in_database)
                   .pluck(:serial).sum { |text| WarrantySerials.serial_lines(text).size }
  end

  # What is wrong with voucher +key+ = +id+ holding +after+ serials of
  # product +pid+, nil when nothing: a product its lines do not carry (only
  # when serials are being put there), or, tracked by serial, a count other
  # than its units.
  def serial_balance_problem(key, id, pid, after, adding: true)
    klass = self.class.reflect_on_association(VoucherLinked::VOUCHER_KEYS.fetch(key))&.klass
    voucher = klass&.find_by(id: id)
    return unless voucher.respond_to?(:line_items)

    product = Product.unscoped.find_by(id: pid)
    name = "#{voucher.model_name.human} #{voucher.try(:code_or_number) || "##{voucher.id}"}"
    units = voucher.line_items.select { |line| line.product_id == pid.to_i }.sum { |line| line.quantity.to_f }
    if units <= 0
      return adding && after.positive? ? "#{product&.title} is not on #{name} — serials go only on a product its lines carry" : nil
    end
    return if !product&.with_serial || after == units

    count = units % 1 == 0 ? units.to_i : units
    "#{product.title}: #{name} carries #{count} #{'unit'.pluralize(count)}, so it needs #{count} " \
      "#{'serial'.pluralize(count)}, one per unit — this would leave it #{after}"
  end

  # Each serial once, not already on another row of the same voucher, and one
  # this side may take.
  def serials_allowed
    serials = serial.to_s.split(/\r?\n/).map { |s| s.strip.upcase }.reject(&:blank?)
    errors.add(:serial, 'needs at least one serial, one per line') if serials.empty?
    key = voucher_key
    errors.add(:base, 'Pick the voucher these serials belong to') unless key
    return if serials.empty? || key.nil? || product_id.blank?

    twice = serials.tally.select { |_, n| n > 1 }.keys
    errors.add(:base, "Serial entered twice: #{twice.join(', ')}") if twice.any?

    siblings = ProductWarranty.where(key => self[key]).where.not(id: id).pluck(:serial)
                              .flat_map { |text| text.to_s.split(/\r?\n/).map { |s| s.strip.upcase } }
    on_voucher = serials & siblings
    errors.add(:base, "Serial already on this voucher: #{on_voucher.join(', ')}") if on_voucher.any?

    # Only serials new to this row are checked, as on the voucher forms
    # (VoucherSerials): one it held under this product and voucher stays.
    held = if persisted? && product_id_in_database == product_id && attribute_in_database(key) == self[key]
             serial_in_database.to_s.split(/\r?\n/).map { |s| s.strip.upcase }
           else
             []
           end
    fresh = serials.uniq - held
    return if fresh.empty?

    side, refused = SERIAL_CHECKS.fetch(key)
    SerialStock.refusals(fresh, side: side, refused: refused, product_id: product_id,
                                voucher_type: SerialStock::VOUCHER_KEYS.key(key.to_sym), voucher_id: self[key])
               .each { |message| errors.add(:base, message) }
  end

  # The voucher is looked up afresh: the standalone warranty form can move the
  # row to another voucher, and #voucher memoizes.
  def sync_warranty_serials
    remove_instance_variable(:@voucher) if instance_variable_defined?(:@voucher)
    WarrantySerials.sync(self)
  end
end
