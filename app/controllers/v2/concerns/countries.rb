# app/controllers/v2/concerns/cities.rb
module V2
  module Concerns
    module Countries
      extend ActiveSupport::Concern

      def default_countries_report(model_name, ransack_object)
        @model_details = ransack_object.result
                    .left_outer_joins(:contacts)
                    .group(:title)
                    .count

      end
    end
  end
end
