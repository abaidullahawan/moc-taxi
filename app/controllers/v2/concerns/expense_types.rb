# app/controllers/v2/concerns/Users.rb
module V2
  module Concerns
    module ExpenseTypes
      extend ActiveSupport::Concern
      def default_expense_types_report(model_name, ransack_object)
        @model_details = ransack_object.result
                    .left_outer_joins(:expense_entries)
                    .group(:title)
                    .count

      end
    end
  end
end
