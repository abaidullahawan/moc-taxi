module V2
  module Concerns
    module ProductCategories
      extend ActiveSupport::Concern

      def default_product_categories_report(model_name, ransack_object)
        @model_details = ransack_object.result
                    .left_outer_joins(:products)
                    .group(:title)
                    .count

      end
    end
  end
end
