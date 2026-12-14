# frozen_string_literal: true

# Each line's share of its bill's discount, for reports that add sale or sale
# return lines up by product (ReportsController#product_report).
#
# The voucher form takes one Discount for the whole bill and keeps it on the
# header (sales / sale_returns.discount_price). The line's own discount_price
# is a hidden field left at 0, so summing it showed every product with no
# discount and a profit that ignored the bill's discount.
#
# A line's discount is its own discount_price plus a share of whatever the
# header holds beyond its lines' discounts, in proportion to the line's
# total_sale_price (evenly when the bill's lines add up to 0). A bill's lines
# then add up to its header discount, as the ledger books it, and an older
# bill whose discount sits on its lines counts as it did before.
module BillDiscountShare
  extend ActiveSupport::Concern

  class_methods do
    # Joins every line to its bill's header (bill_headers) and to the totals
    # of all the bill's lines (bill_lines), not only the ones a report's date
    # or product filter keeps, so a filtered report still shares out the
    # whole bill.
    def with_bill_discount
      bill_key = "#{table_name}.#{bill_foreign_key}"
      joins("LEFT JOIN #{bill_table_name} bill_headers ON bill_headers.id = #{bill_key}")
        .joins(<<~SQL.squish)
          LEFT JOIN (
            SELECT #{bill_foreign_key} AS bill_id,
                   SUM(COALESCE(total_sale_price, 0)) AS sale_total,
                   SUM(COALESCE(discount_price, 0)) AS line_discounts,
                   COUNT(*) AS line_count
            FROM #{table_name} WHERE deleted_at IS NULL GROUP BY #{bill_foreign_key}
          ) bill_lines ON bill_lines.bill_id = #{bill_key}
        SQL
    end

    # The line's discount, for a SELECT on #with_bill_discount.
    def bill_discount_sql
      <<~SQL.squish
        COALESCE(#{table_name}.discount_price, 0) + COALESCE(
          GREATEST(COALESCE(bill_headers.discount_price, 0) - bill_lines.line_discounts, 0)
          * CASE WHEN bill_lines.sale_total <> 0
                 THEN COALESCE(#{table_name}.total_sale_price, 0) / bill_lines.sale_total
                 ELSE 1 / bill_lines.line_count END,
          0)
      SQL
    end

    private

    # SaleItem -> sales.sale_id, SaleReturnItem -> sale_returns.sale_return_id.
    def bill_association
      reflect_on_association(name.delete_suffix('Item').underscore)
    end

    def bill_table_name
      bill_association.klass.table_name
    end

    def bill_foreign_key
      bill_association.foreign_key
    end
  end
end
