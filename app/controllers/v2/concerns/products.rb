module V2
  module Concerns
    module Products
      extend ActiveSupport::Concern

      def default_products_report(model_name, ransack_object)
        @model_details = ransack_object.result
                    .left_outer_joins(:orders)
                    .group(:title)
                    .count

      end
    end
  end
end
