module V2
  module Concerns
    module Items
      extend ActiveSupport::Concern

      def default_items_report(model_name, ransack_object)
        @model_details = ransack_object.result
                    .left_outer_joins(:item_type)
                    .group(:title)
                    .count
      end
    end
  end
end
