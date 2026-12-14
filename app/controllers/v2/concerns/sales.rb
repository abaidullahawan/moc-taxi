# frozen_string_literal: true

# Analytics report methods for the Sale (sales invoice) voucher model.
#
# One public method per seeded Report whose report_model is "sales". The
# V2::Zerobase::AnalyticsController dispatches by normalising the report title
# (downcase, spaces -> underscores) and calling `send(method_name, model_name,
# ransack_object)`. Each method returns a { label => number } hash that the
# analytics view renders as chart data.
module V2
  module Concerns
    module Sales
      extend ActiveSupport::Concern

      # SQL for the outstanding balance on a voucher header.
      SALE_REMAINING_SQL = 'COALESCE(total_bill,0) - COALESCE(discount_price,0) - COALESCE(amount,0)'

      def default_sales_report(model_name, ransack_object)
        ransack_object.result
                      .group("DATE(created_at)")
                      .order("DATE(created_at)")
                      .sum(Arel.sql('COALESCE(total_bill,0)'))
                      .transform_keys(&:to_s)
      end

      def today_sales(model_name, ransack_object)
        model = model_name.constantize
        model.where(created_at: Date.current.all_day)
             .group(:kind)
             .sum(Arel.sql('COALESCE(total_bill,0)'))
             .transform_keys { |k| k.to_s }
      end

      def sales_by_company(model_name, ransack_object)
        ransack_object.result
                      .joins("LEFT JOIN sys_users ON sys_users.id = sales.sys_user_id")
                      .group("COALESCE(sys_users.name, 'Unknown')")
                      .order(Arel.sql("SUM(COALESCE(total_bill,0)) DESC"))
                      .sum(Arel.sql('COALESCE(sales.total_bill,0)'))
                      .transform_keys(&:to_s)
      end

      def sales_by_account(model_name, ransack_object)
        ransack_object.result
                      .joins("LEFT JOIN accounts ON accounts.id = sales.account_id")
                      .group("COALESCE(accounts.title, 'Unassigned')")
                      .order(Arel.sql("SUM(COALESCE(total_bill,0)) DESC"))
                      .sum(Arel.sql('COALESCE(sales.total_bill,0)'))
                      .transform_keys(&:to_s)
      end

      def sales_by_kind(model_name, ransack_object)
        kinds = model_name.constantize.kinds
        ransack_object.result
                      .group(:kind)
                      .sum(Arel.sql('COALESCE(total_bill,0)'))
                      .transform_keys { |k| (kinds.key(k) || k).to_s.titleize }
      end

      def sales_volume_trends(model_name, ransack_object)
        ransack_object.result
                      .group("DATE(created_at)")
                      .order("DATE(created_at)")
                      .sum(Arel.sql('COALESCE(total_bill,0)'))
                      .transform_keys(&:to_s)
      end

      def pending_sales_payments(model_name, ransack_object)
        ransack_object.result
                      .where("#{SALE_REMAINING_SQL} > 0")
                      .group("DATE(created_at)")
                      .order("DATE(created_at)")
                      .count
                      .transform_keys(&:to_s)
      end

      def fully_paid_sales(model_name, ransack_object)
        ransack_object.result
                      .where("ROUND(#{SALE_REMAINING_SQL}, 2) = 0")
                      .group("DATE(created_at)")
                      .order("DATE(created_at)")
                      .count
                      .transform_keys(&:to_s)
      end

      def overpaid_sales(model_name, ransack_object)
        ransack_object.result
                      .where("#{SALE_REMAINING_SQL} < 0")
                      .group("DATE(created_at)")
                      .order("DATE(created_at)")
                      .count
                      .transform_keys(&:to_s)
      end

      def sales_discount_summary(model_name, ransack_object)
        ransack_object.result
                      .joins("LEFT JOIN sys_users ON sys_users.id = sales.sys_user_id")
                      .group("COALESCE(sys_users.name, 'Unknown')")
                      .order(Arel.sql("SUM(COALESCE(discount_price,0)) DESC"))
                      .sum(Arel.sql('COALESCE(sales.discount_price,0)'))
                      .transform_keys(&:to_s)
      end

      def top_customers_by_billing(model_name, ransack_object)
        ransack_object.result
                      .joins("LEFT JOIN sys_users ON sys_users.id = sales.sys_user_id")
                      .group("COALESCE(sys_users.name, 'Unknown')")
                      .order(Arel.sql("SUM(COALESCE(total_bill,0)) DESC"))
                      .limit(20)
                      .sum(Arel.sql('COALESCE(sales.total_bill,0)'))
                      .transform_keys(&:to_s)
      end

      def trips_per_sale(model_name, ransack_object)
        ransack_object.result
                      .joins("LEFT JOIN sale_items ON sale_items.sale_id = sales.id")
                      .group("sales.id")
                      .order("sales.id")
                      .count("sale_items.id")
                      .then { |counts| VoucherCode.keyed_by_code(ransack_object.klass, counts) }
      end
    end
  end
end
