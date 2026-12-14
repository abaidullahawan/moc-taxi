# frozen_string_literal: true

# The voucher, order and settlement tables' amounts, quantities and rates are
# DECIMAL in MySQL since 20261119120000_change_voucher_amounts_to_decimal. As
# FLOAT they kept about seven significant digits and read back with six, so a
# bill of 1,353,656.80 showed, and re-saved, as 1,353,660.
#
# Ruby still reads them as Float, as it always has. The views, the arithmetic
# and the voucher forms' scripts all expect one: a BigDecimal goes out in JSON
# as a string ("145029.8"), which a script adding amounts up would join as
# text. A double carries every DECIMAL(15,2) or (15,4) value closely enough to
# print it and save it back unchanged, and MySQL rounds what is saved to the
# column's scale.
#
# Only a column that is DECIMAL on the connected database is re-typed, so a
# tenant still on FLOAT, or without the column, reads as before. gst and
# gst_amount were DECIMAL already and stay BigDecimal.
#
# Raw SQL over these columns (pluck / pick / select of SUM(...)) is typed by
# the driver, not here, and comes back as BigDecimal now: call .to_f on it
# before it goes out as JSON.
module FloatAmounts
  extend ActiveSupport::Concern

  NAMES = %w[
    total_bill amount discount_price carriage loading labour party_rent vat vat_prct service_charge
    quantity cost_price sale_price total_cost_price total_sale_price remaining_quantity extra_expence
    extra_quantity panelty_pandri rent_pandri total_pandri_bill marla square_feet thakadar_mazdoori
    balance_qty
  ].to_set.freeze

  class_methods do
    def load_schema!
      super
      columns_hash.each_value do |column|
        next unless column.type == :decimal && NAMES.include?(column.name)

        define_attribute(column.name, ActiveModel::Type::Float.new,
                         default: column.default, user_provided_default: false)
      end
    end
  end
end
