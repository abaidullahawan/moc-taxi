# frozen_string_literal: true

# A return -- or a Damage, held the same way (Settlement) -- takes back no more
# of a product (or item) than its party was sold
# -- on a purchase return, than was bought from them -- less what came back
# already, and, when made from an invoice, no more than that invoice carried.
# A purchase return also sends back no more than is in stock. See
# ReturnLimit for what counts.
#
# The voucher's form sets check_return_limit on create/update, as it sets
# require_serials, so nothing else that saves an older return is held up. The
# form shows the same limit on each line as it is entered (billing_totals.js,
# checkReturnLimits); this is the rule for a request that skipped it.
#
# An edit is checked only where it takes back more than the return held as
# saved, for the same party and invoice: a return saved before this rule, past
# its limit, can still have its price or notes corrected.
module VoucherReturnLimit
  extend ActiveSupport::Concern

  included do
    attr_accessor :check_return_limit

    validate :within_return_limit, if: :check_return_limit
  end

  # The invoice this return reverses (sale_id / purchase_id), if it was made
  # from one.
  def return_source_id
    public_send(ReturnLimit.side_of(self).source_key)
  end

  # { key => quantity } of the lines being saved, keyed as ReturnLimit#for.
  def return_quantities(lines = line_items.reject(&:marked_for_destruction?))
    lines.each_with_object(Hash.new(0.0)) do |line, out|
      key = ReturnLimit.key_of(line)
      out[key] += line.quantity.to_f if key
    end
  end

  # One message per key of +wanted+ ({ key => quantity }) past what is left
  # to return for this return's party and invoice, or, on a purchase return,
  # past the stock. A key nothing holds yet (no party, no invoice, no stock
  # rule) passes.
  def return_limit_refusals(wanted)
    wanted = wanted.select { |_, quantity| quantity > ReturnLimit::EPSILON }
    return [] if wanted.empty?

    limits = ReturnLimit.new(self.class, sys_user_id: sys_user_id, source_id: return_source_id,
                                         except_id: id, direction: try(:direction),
                                         branch_id: (Branch.public_id(branch_id) if has_attribute?(:branch_id)))
                        .for(wanted.keys)
    titles = return_line_titles(wanted.keys)
    wanted.filter_map do |key, quantity|
      limit = limits[key]
      limit.refusal(titles[key], quantity) if limit && quantity > limit.returnable + ReturnLimit::EPSILON
    end
  end

  private

  def within_return_limit
    held = same_party_and_invoice? ? ReturnLimit.held(self) : Hash.new(0.0)
    wanted = return_quantities.select { |key, quantity| quantity > held[key] + ReturnLimit::EPSILON }
    return_limit_refusals(wanted).each { |message| errors.add(:base, message) }
  end

  def same_party_and_invoice?
    persisted? && !sys_user_id_changed? && !public_send(:"#{ReturnLimit.side_of(self).source_key}_changed?")
  end

  def return_line_titles(keys)
    ids = keys.group_by(&:first).transform_values { |group| group.map(&:last) }
    titles = {}
    { product_id: Product, item_id: Item }.each do |column, klass|
      next unless ids[column]

      klass.unscoped.where(id: ids[column]).pluck(:id, :title).each { |id, title| titles[[column, id]] = title }
    end
    keys.index_with { |key| titles[key].presence || "#{key.first == :product_id ? 'Product' : 'Item'} ##{key.last}" }
  end
end
