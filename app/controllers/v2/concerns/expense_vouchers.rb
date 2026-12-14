# app/controllers/v2/concerns/expense_vouchers.rb
module V2
  module Concerns
    module ExpenseVouchers
      extend ActiveSupport::Concern

      def default_expense_vouchers_report(model_name, ransack_object)
        @model_details = ransack_object.result
                    .left_outer_joins(:expense_type)
                    .group('COALESCE(expense_types.title, "Uncategorized")')
                    .sum(:amount)
                    .transform_keys(&:to_s)

      end
    end
  end
end

