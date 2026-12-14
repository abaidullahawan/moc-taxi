# One day's run of a production formula (Production).
#
# The formula fixes the estimate: each of its materials, times the units
# produced, is what the run should have used. What was actually used is typed
# per material (actual_quantities, keyed by the formula material's id) and
# starts out as the estimate. Both are costed at the formula's rate, and the
# run's total is the materials actually used plus the formula's operation cost
# for the units made.
#
# The formula's figures are copied onto the run and its rows when the formula
# is picked (or changed), so editing the formula later leaves booked days as
# they were. Everything derived is recomputed here on every save -- never taken
# from the form.
#
# Stock: every run is booked as a Settlement of kind Production (Purchase ->
# Damage / Settlement), with no party and no money. Its lines are the raw
# materials actually used, which leave stock as a supplier damage does, and the
# quantity made of the formula's product, which comes into stock (SettlementItem
# #produced?). A save brings the voucher's lines into step with the run -- the
# stock moves by the difference, logged as one net change per product with the
# voucher as the cause -- and deleting the run deletes its voucher, which gives
# everything back. The voucher is changed only from here (Settlement
# #keep_production_voucher).
class DailyProduction < ApplicationRecord
  belongs_to :production, optional: true # the formula; nil once it is deleted
  belongs_to :product, optional: true
  belongs_to :settlement, optional: true, inverse_of: :daily_production # its Production voucher
  has_many :daily_production_materials, -> { order(:id) },
           dependent: :delete_all, autosave: true, inverse_of: :daily_production

  has_paper_trail ignore: [:updated_at]
  # The branch the materials come from and the product goes to; its
  # Production voucher takes the same (Branch).
  include VoucherBranch

  validates :date, presence: true
  validates :quantity, numericality: { greater_than: 0 }
  validate :formula_selected
  validate :formula_has_materials
  validate :actual_quantities_valid

  before_validation :apply_formula
  after_save :sync_settlement!
  # First, so the voucher is gone (and the stock back) before the run is.
  before_destroy :remove_settlement!, prepend: true

  # { "<material_id>" => "12.5" } from the form's Actual used column.
  def actual_quantities=(value)
    @actual_quantities = value.respond_to?(:to_unsafe_h) ? value.to_unsafe_h : value.to_h
    @actual_quantities = @actual_quantities.transform_keys(&:to_s)
  end

  attr_reader :actual_quantities

  # The rows that make up the run -- not those a formula change is replacing.
  def material_rows
    daily_production_materials.reject(&:marked_for_destruction?)
  end

  # One row's attributes per material of +formula+, for one unit produced.
  def self.row_attributes_for(formula)
    formula.materials.includes(:item, :product).order(:id).filter_map do |material|
      next if material.item_id.blank? && material.product_id.blank?

      # The ids, then the loaded records where they still exist (no query per
      # row). Not item: nil -- that would clear item_id for a deleted item.
      { material_id: material.id, item_id: material.item_id.presence, product_id: material.product_id.presence,
        item: material.item, product: material.product,
        unit_quantity: material.quantity.to_d, cost_price: material.cost_price.to_d }.compact
    end
  end

  # Unsaved rows for +formula+, for the form to clone when it is picked.
  def self.rows_for(formula)
    row_attributes_for(formula).map { |attributes| DailyProductionMaterial.new(attributes) }
  end

  def variance_cost
    actual_cost.to_d - estimated_cost.to_d
  end

  def unit_cost
    quantity.to_d.positive? ? total_cost.to_d / quantity.to_d : 0
  end

  def formula_title
    product&.title.presence || (production_id ? "Formula ##{production_id}" : 'Deleted formula')
  end

  # What the run's voucher has taken out of stock, per product or raw item:
  # { ['Product', 12] => 7.0 } -- its raw material lines as saved, whatever the
  # loaded rows now hold. The form adds it back to show what the run can draw on.
  def stock_taken_in_database
    taken = Hash.new(0)
    return taken unless settlement_id

    SettlementItem.where(settlement_id: settlement_id, purchase_sale_type: SettlementItem.purchase_sale_types['Sale_type'])
                  .pluck(:item_id, :product_id, :quantity).each do |item_id, product_id, quantity|
      key = item_id ? ['Item', item_id] : (['Product', product_id] if product_id)
      taken[key] += quantity.to_d if key
    end
    taken
  end

  # The voucher's lines as they should stand: each raw material actually used
  # (out of stock), then the product made (into stock).
  def settlement_lines
    used = material_rows.filter_map do |row|
      next unless row.stock_key

      { item_id: row.item_id, product_id: (row.product_id unless row.item_id), quantity: row.actual_quantity.to_f,
        cost_price: row.cost_price.to_f, total_cost_price: row.actual_cost.to_f, purchase_sale_type: 'Sale_type' }
    end
    return used unless product_id

    used + [{ item_id: nil, product_id: product_id, quantity: quantity.to_f, cost_price: unit_cost.to_f.round(4),
              total_cost_price: total_cost.to_f, purchase_sale_type: 'Return_type' }]
  end

  # Copies the formula in when it is new or changed, then works every figure
  # out from the rows. Runs before validation; the new form calls it to open
  # with a formula's rows already loaded.
  def apply_formula
    copy_formula if production && (new_record? || production_id_changed?)

    units = quantity.to_d
    material_rows.each do |row|
      row.estimated_quantity = (row.unit_quantity.to_d * units).round(3)
      key = row.material_id.to_s
      if actual_quantities&.key?(key)
        # Blank stays blank, for actual_quantities_valid to name.
        row.actual_quantity = actual_quantities[key].to_s.strip.presence&.to_d
      elsif row.actual_quantity.nil?
        row.actual_quantity = row.estimated_quantity
      end
      row.estimated_cost = (row.estimated_quantity * row.cost_price.to_d).round(2)
      row.actual_cost = (row.actual_quantity.to_d * row.cost_price.to_d).round(2)
    end

    self.operation_cost = (unit_operation_cost.to_d * units).round(2)
    self.estimated_cost = material_rows.sum { |row| row.estimated_cost.to_d }
    self.actual_cost = material_rows.sum { |row| row.actual_cost.to_d }
    self.total_cost = actual_cost + operation_cost
  end

  # Books the run as its Production voucher now. Every save does it; this is
  # for runs saved before vouchers existed (bin/rails daily_productions:settle).
  def settle!
    transaction { sync_settlement! }
  end

  private

  # After every save: the run's Production voucher, made on the first save and
  # brought into step on the later ones. Lines are rebuilt only when they no
  # longer match -- the old ones really destroyed (each gives its stock back),
  # the new ones created (each takes it) -- inside one stock-log block, so the
  # log shows the net change per product, not the round trip.
  def sync_settlement!
    voucher = settlement || Settlement.new(direction: 'purchase', kind: 'Production', amount: 0, total_bill: 0,
                                           status: 'Clear')
    voucher.changed_by_daily_production = true
    voucher.assign_attributes(created_at: booked_at(voucher), reference_no: "DP-#{id}",
                              comment: "Daily production ##{id}: #{quantity.to_d.to_s('F').sub(/\.0\z/, '')} × #{formula_title}")
    voucher.branch_id = branch_id if has_attribute?(:branch_id) && voucher.has_attribute?(:branch_id)
    voucher.user_name ||= Current.user&.name.presence || 'System'
    wanted = settlement_lines

    ProductStockLog.attributing(voucher) do
      if voucher.new_record?
        day = voucher.created_at.all_day
        voucher.voucher_id = Settlement.where(created_at: day).count + 1
        wanted.each { |attributes| voucher.settlement_items.build(attributes) }
        voucher.save!
        update_column(:settlement_id, voucher.id)
        self.settlement = voucher
      else
        voucher.save! if voucher.changed?
        lines = voucher.settlement_items.reload.to_a
        unless lines.map { |line| line_signature(line.attributes.symbolize_keys) }.sort ==
               wanted.map { |attributes| line_signature(attributes) }.sort &&
               lines.none? { |line| line.has_attribute?(:branch_id) && !Branch.same?(line.branch_id, voucher.branch_id) }
          lines.each(&:really_destroy!)
          wanted.each { |attributes| voucher.settlement_items.create!(attributes) }
        end
      end
    end
  end

  # The run's voucher goes with it, giving back what its lines moved.
  def remove_settlement!
    voucher = settlement or return
    voucher.changed_by_daily_production = true
    ProductStockLog.attributing(voucher) { voucher.really_destroy! }
  end

  # The voucher is dated the run's day, keeping the time it was first booked.
  def booked_at(voucher)
    clock = voucher.created_at || Time.current
    Time.zone.local(date.year, date.month, date.day, clock.hour, clock.min, clock.sec)
  end

  def line_signature(attributes)
    [attributes[:item_id], attributes[:product_id], attributes[:quantity].to_f.round(6),
     attributes[:cost_price].to_f.round(4), attributes[:total_cost_price].to_f.round(2),
     attributes[:purchase_sale_type].to_s]
  end

  # The formula's product, operation cost and materials, as they are today.
  def copy_formula
    self.product_id = production.product_id
    self.unit_operation_cost = production.operation_cost.to_d
    daily_production_materials.each(&:mark_for_destruction)
    # build, not <<: on a saved run << would write the row before validation.
    self.class.row_attributes_for(production).each { |attributes| daily_production_materials.build(attributes) }
  end

  # Only when picked: a deleted formula nullifies production_id, and the run
  # must stay editable after that.
  def formula_selected
    return unless new_record? || production_id_changed?

    errors.add(:base, 'Select a production formula') if production.nil?
  end

  def formula_has_materials
    return unless production && (new_record? || production_id_changed?)

    errors.add(:base, 'The selected formula has no materials. Add them to the formula first.') if material_rows.empty?
  end

  def actual_quantities_valid
    material_rows.each do |row|
      next if row.actual_quantity.present? && row.actual_quantity >= 0

      errors.add(:base, "Actual used for #{row.title} must be 0 or more")
    end
  end
end
