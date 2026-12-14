# frozen_string_literal: true

# A product (or raw item) goes on one line of a purchase or sale (and their
# returns): more of it is that line's quantity, not a second line. The form refuses the second pick
# (billing_totals.js, lineAlreadyHas); this is the same rule for anything that
# gets past it -- a double submit, the legacy Bootstrap form.
#
# Only lines being added or switched to that product count, so a voucher saved
# with repeats before this rule still opens and saves as long as those lines
# are left alone. A Sale_type and a Return_type line of one product are two
# different things and may both be there.
#
#   include VoucherSingleLinePerProduct
module VoucherSingleLinePerProduct
  extend ActiveSupport::Concern

  included do
    validate :each_product_on_one_line
  end

  private

  def each_product_on_one_line
    live = line_items.reject(&:marked_for_destruction?)
    %i[product_id item_id].each do |key|
      live.select { |line| line[key].present? }
          .group_by { |line| [line[key], line.purchase_sale_type.to_s] }
          .each_value do |lines|
            next if lines.size < 2
            next unless lines.any? { |line| line.new_record? || line.will_save_change_to_attribute?(key) }

            title = (key == :product_id ? lines.first.product&.title : lines.first.item&.title).presence || 'A product'
            errors.add(:base, "#{title} is on #{lines.size} lines — keep one line and change its quantity")
          end
    end
  end
end
