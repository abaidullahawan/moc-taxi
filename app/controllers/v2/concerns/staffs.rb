# app/controllers/v2/concerns/Staffs.rb
module V2
  module Concerns
    module Staffs
      extend ActiveSupport::Concern

      def default_staffs_report(model_name, ransack_object)
        @model_details = ransack_object.result
                    # .left_outer_joins(:contacts)
                    .group(:name)
                    .count

      end
    end
  end
end
