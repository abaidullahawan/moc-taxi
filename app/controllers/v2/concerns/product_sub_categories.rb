module V2
  module Concerns
    module ProductSubCategories
      extend ActiveSupport::Concern

      def default_product_sub_categories_report(model_name, ransack_object)
        @model_details = ransack_object.result
                    .left_outer_joins(:products)
                    .group(:title)
                    .count

      end
    end
  end
end
