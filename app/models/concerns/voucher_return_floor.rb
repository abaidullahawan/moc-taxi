# frozen_string_literal: true

# An invoice keeps at least what was taken back from it: a sale (purchase) may
# not be edited down to less of a product than the returns made from it
# (sale_returns.sale_id / purchase_returns.purchase_id) and the Damages against
# it took back, nor archived while any of them is live. Otherwise the goods
# come back into stock twice -- on the return, and off the invoice -- while a
# returned serial comes back once, so the warranty pages' Remaining falls
# below the stock for good (seen on a sale whose line was removed after its
# return).
#
# The voucher forms set check_return_floor on update, as they set
# require_serials; archiving is refused wherever it is done
# (#return_floor_refusal, before_destroy).
module VoucherReturnFloor
  extend ActiveSupport::Concern

  included do
    attr_accessor :check_return_floor

    validate :keeps_what_came_back, on: :update, if: :check_return_floor
    before_destroy :refuse_archive_with_returns, prepend: true
  end

  # { key => quantity } taken back from this invoice by its live returns and
  # Damages, keyed as ReturnLimit keys lines.
  def returned_quantities
    out = Hash.new(0.0)
    return out unless persisted?

    side = ReturnLimit.side("#{self.class.name}Return")
    add = lambda do |rows|
      rows.each do |product_id, item_id, quantity|
        key = ReturnLimit.key_for(product_id, item_id)
        out[key] += quantity.to_f if key
      end
    end
    returns = side.returns_class.where(side.source_key => id)
    add.call(side.lines_of(side.returns_class).where(side.returns_class.name.foreign_key => returns.select(:id))
                 .pluck(:product_id, :item_id, :quantity))
    if Settlement.table_exists? && Settlement.column_names.include?(side.source_key.to_s)
      damages = Settlement.where(side.source_key => id, direction: side.direction, kind: 'Damage')
      add.call(SettlementItem.where(settlement_id: damages.select(:id)).pluck(:product_id, :item_id, :quantity))
    end
    out
  end

  # Why this invoice may not be archived, nil when it may.
  def return_floor_refusal
    side = ReturnLimit.side("#{self.class.name}Return")
    returns = side.returns_class.where(side.source_key => id).to_a
    return if returns.empty? && returned_quantities.values.none?(&:positive?)

    names = returns.map(&:code_or_number).join(', ')
    "#{model_name.human} #{code_or_number} has #{side.returns_class.model_name.human.downcase.pluralize} made from it" \
      "#{" (#{names})" if names.present?}. Archive #{returns.size == 1 ? 'that return' : 'those'} first."
  end

  private

  def keeps_what_came_back
    back = returned_quantities.select { |_, q| q > ReturnLimit::EPSILON }
    return if back.empty?

    carried = Hash.new(0.0)
    line_items.reject(&:marked_for_destruction?).each do |line|
      key = ReturnLimit.key_of(line)
      carried[key] += line.quantity.to_f if key
    end
    titles = return_floor_titles(back.keys)
    back.each do |key, quantity|
      next if carried[key] + ReturnLimit::EPSILON >= quantity

      errors.add(:base, "#{titles[key]}: #{ReturnLimit.qty(quantity)} already came back on a return of this " \
                        "#{model_name.human.downcase}, so it must keep at least #{ReturnLimit.qty(quantity)} " \
                        "(it would have #{ReturnLimit.qty(carried[key])}). Change the return first.")
    end
  end

  def refuse_archive_with_returns
    reason = return_floor_refusal
    return unless reason

    errors.add(:base, reason)
    throw :abort
  end

  def return_floor_titles(keys)
    ids = keys.group_by(&:first).transform_values { |group| group.map(&:last) }
    titles = {}
    { product_id: Product, item_id: Item }.each do |column, klass|
      next unless ids[column]

      klass.unscoped.where(id: ids[column]).pluck(:id, :title).each { |id, title| titles[[column, id]] = title }
    end
    keys.index_with { |key| titles[key].presence || "#{key.first == :product_id ? 'Product' : 'Item'} ##{key.last}" }
  end
end
