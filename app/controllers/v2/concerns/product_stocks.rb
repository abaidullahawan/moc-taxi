module V2
  module Concerns
    module ProductStocks
      extend ActiveSupport::Concern

      def default_product_stock_report(model_name, ransack_object)
        @model_details = ransack_object.result
                    .left_outer_joins(:product)
                    .group("products.title")
                    .count



      end
    end
  end
end
