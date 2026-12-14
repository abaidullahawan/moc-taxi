# frozen_string_literal: true

# The product form's rules for a product tracked by serial, so its serials in
# stock (the warranty pages' Remaining) stay its stock:
#
#   * its stock is not typed in by hand once it is tracked: it moves with the
#     invoices, and a serial stock-take corrects the serials (a hand edit left
#     the serials of the units it took out in stock, or put in units with no
#     serial);
#   * stock it is given with no invoice -- created with stock, or switched to
#     "tracked by serial" with stock -- comes with that many serials
#     (opening_serials, one per line), saved as an OpeningStock adjustment.
#
# Only the product form asks for this (form_edit, set by its controller):
# invoices change the stock through the same model, line by line.
module ProductSerialStock
  extend ActiveSupport::Concern

  included do
    attr_accessor :form_edit, :opening_serials

    validate :stock_not_hand_edited, on: :update, if: :form_edit
    validate :opening_serials_given, if: :form_edit
    after_save :save_opening_serials, if: :form_edit
  end

  # How many units need serials entered with this save: the stock less the
  # serials already in stock, once the product is (or becomes) tracked; 0 when
  # nothing is asked.
  def opening_serials_needed
    return 0 unless with_serial && serial_adjustments_available?
    return 0 if persisted? && with_serial_in_database # already tracked: a stock-take, not this form

    units = stock.to_f.floor
    units -= SerialNumber.in_stock_counts([id]).fetch(id, 0) if persisted?
    [units, 0].max
  end

  def opening_serial_list
    WarrantySerials.serial_lines(opening_serials)
  end

  private

  def stock_not_hand_edited
    return unless with_serial_in_database && with_serial && will_save_change_to_stock?

    errors.add(:stock, 'of a product tracked by serial changes only with its invoices. Use Serial stock-take to ' \
                       'match its serials to the shelf.')
  end

  def opening_serials_given
    needed = opening_serials_needed
    serials = opening_serial_list
    return if needed.zero? && serials.empty?

    noun = imei? ? 'IMEI' : 'serial number'
    if serials.size != needed
      errors.add(:base, "Enter the #{needed} #{needed == 1 ? noun : noun.pluralize} of the units in stock " \
                        "(one per line) — #{serials.size} entered.")
      return
    end

    # A phone's opening stock is its IMEI 1s, so each must be an IMEI.
    if imei?
      bad = serials.filter_map { |s| Imei.problem(s) }
      return errors.add(:base, "Not an IMEI: #{bad.join('; ')}.") if bad.any?
    end

    known = SerialNumber.where(title: serials).distinct.pluck(:title)
    return if known.empty?

    errors.add(:base, "Already in the system, so not new stock: #{known.join(', ')}.")
  end

  def save_opening_serials
    serials = opening_serial_list
    return if serials.empty? || !serial_adjustments_available?

    # In the branch the stock went to (BranchStock.within, around the save).
    branch = SerialAdjustment.branch_column? ? { branch_id: Branch.public_id(Current.stock_branch_id) } : {}
    adjustment = SerialAdjustment.create!(product_id: id, kind: 'OpeningStock', batch: SecureRandom.hex(8),
                                          note: 'Opening stock, entered with the product', stock_at: stock,
                                          in_stock_before: 0, **branch)
    adjustment.product_warranties.create!(product_id: id, serial: serials.join("\r\n"))
    self.opening_serials = nil
  end

  def serial_adjustments_available?
    SerialAdjustment.table_exists? &&
      ProductWarranty.connection.schema_cache.columns_hash(ProductWarranty.table_name).key?('serial_adjustment_id')
  end
end
