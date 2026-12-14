module V2
  module Concerns
    module AccountTypes
      extend ActiveSupport::Concern

      def default_account_type_report(model_name, ransack_object)
        @model_details = ransack_object.result
                    .left_outer_joins(:accounts)
                    .group(:title)
                    .count

      end
    end
  end
end
