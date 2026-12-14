# app/controllers/v2/concerns/expenses.rb
module V2
  module Concerns
    module Expenses
      extend ActiveSupport::Concern

      def default_expenses_report(model_name, ransack_object)
        @model_details = ransack_object.result
                    .left_outer_joins(expense_entries: :expense_type)
                    .group('COALESCE(expense_types.title, "Uncategorized")')
                    .sum(Arel.sql('COALESCE(expense_entries.amount, 0) + COALESCE(expense_entries.credit, 0)'))
                    .transform_keys(&:to_s)
      end
    end
  end
end

