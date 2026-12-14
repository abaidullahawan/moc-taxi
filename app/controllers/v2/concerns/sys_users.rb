# app/controllers/v2/concerns/Users.rb
module V2
  module Concerns
    module SysUsers
      extend ActiveSupport::Concern

      def default_system_users_report(model_name, ransack_object)
        @model_details = ransack_object.result
                    # .left_outer_joins(:contacts)
                    .group(:name)
                    .count

      end
    end
  end
end
