# frozen_string_literal: true

# Analytics report methods for the Purchase voucher model.
#
# One public method per seeded Report whose report_model is "purchases". The
# V2::Zerobase::AnalyticsController dispatches by normalising the report title
# (downcase, spaces -> underscores) and calling `send(method_name, model_name,
# ransack_object)`. Each method returns a { label => number } hash that the
# analytics view renders as chart data.
module V2
  module Concerns
    module Purchases
      extend ActiveSupport::Concern

      # SQL for the outstanding balance on a voucher header.
      PURCHASE_REMAINING_SQL = 'COALESCE(total_bill,0) - COALESCE(discount_price,0) - COALESCE(amount,0)'

      def default_purchases_report(model_name, ransack_object)
        ransack_object.result
                      .group("DATE(created_at)")
                      .order("DATE(created_at)")
                      .sum(Arel.sql('COALESCE(total_bill,0)'))
                      .transform_keys(&:to_s)
      end

      def today_purchases(model_name, ransack_object)
        model = model_name.constantize
        model.where(created_at: Date.current.all_day)
             .group(:kind)
             .sum(Arel.sql('COALESCE(total_bill,0)'))
             .transform_keys { |k| k.to_s }
      end

      def purchases_by_supplier(model_name, ransack_object)
        ransack_object.result
                      .joins("LEFT JOIN sys_users ON sys_users.id = purchases.sys_user_id")
                      .group("COALESCE(sys_users.name, 'Unknown')")
                      .order(Arel.sql("SUM(COALESCE(total_bill,0)) DESC"))
                      .sum(Arel.sql('COALESCE(purchases.total_bill,0)'))
                      .transform_keys(&:to_s)
      end

      def purchases_by_account(model_name, ransack_object)
        ransack_object.result
                      .joins("LEFT JOIN accounts ON accounts.id = purchases.account_id")
                      .group("COALESCE(accounts.title, 'Unassigned')")
                      .order(Arel.sql("SUM(COALESCE(total_bill,0)) DESC"))
                      .sum(Arel.sql('COALESCE(purchases.total_bill,0)'))
                      .transform_keys(&:to_s)
      end

      def purchases_by_kind(model_name, ransack_object)
        kinds = model_name.constantize.kinds
        ransack_object.result
                      .group(:kind)
                      .sum(Arel.sql('COALESCE(total_bill,0)'))
                      .transform_keys { |k| (kinds.key(k) || k).to_s.titleize }
      end

      def purchase_volume_trends(model_name, ransack_object)
        ransack_object.result
                      .group("DATE(created_at)")
                      .order("DATE(created_at)")
                      .sum(Arel.sql('COALESCE(total_bill,0)'))
                      .transform_keys(&:to_s)
      end

      def pending_purchase_payments(model_name, ransack_object)
        ransack_object.result
                      .where("#{PURCHASE_REMAINING_SQL} > 0")
                      .group("DATE(created_at)")
                      .order("DATE(created_at)")
                      .count
                      .transform_keys(&:to_s)
      end

      def fully_paid_purchases(model_name, ransack_object)
        ransack_object.result
                      .where("ROUND(#{PURCHASE_REMAINING_SQL}, 2) = 0")
                      .group("DATE(created_at)")
                      .order("DATE(created_at)")
                      .count
                      .transform_keys(&:to_s)
      end

      def overpaid_purchases(model_name, ransack_object)
        ransack_object.result
                      .where("#{PURCHASE_REMAINING_SQL} < 0")
                      .group("DATE(created_at)")
                      .order("DATE(created_at)")
                      .count
                      .transform_keys(&:to_s)
      end

      def purchases_discount_summary(model_name, ransack_object)
        ransack_object.result
                      .joins("LEFT JOIN sys_users ON sys_users.id = purchases.sys_user_id")
                      .group("COALESCE(sys_users.name, 'Unknown')")
                      .order(Arel.sql("SUM(COALESCE(discount_price,0)) DESC"))
                      .sum(Arel.sql('COALESCE(purchases.discount_price,0)'))
                      .transform_keys(&:to_s)
      end

      def top_suppliers_by_spend(model_name, ransack_object)
        ransack_object.result
                      .joins("LEFT JOIN sys_users ON sys_users.id = purchases.sys_user_id")
                      .group("COALESCE(sys_users.name, 'Unknown')")
                      .order(Arel.sql("SUM(COALESCE(total_bill,0)) DESC"))
                      .limit(20)
                      .sum(Arel.sql('COALESCE(purchases.total_bill,0)'))
                      .transform_keys(&:to_s)
      end

      def items_per_purchase(model_name, ransack_object)
        ransack_object.result
                      .joins("LEFT JOIN purchase_items ON purchase_items.purchase_id = purchases.id")
                      .group("purchases.id")
                      .order("purchases.id")
                      .count("purchase_items.id")
                      .then { |counts| VoucherCode.keyed_by_code(ransack_object.klass, counts) }
      end
    end
  end
end
