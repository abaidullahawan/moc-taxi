module V2
  module Concerns
    module FollowUps
      extend ActiveSupport::Concern

      # Default analytics report for FollowUps
      # Groups follow ups by assigned user and counts them
      def default_follow_ups_report(model_name, ransack_object)
        @model_details = ransack_object.result
                                       .joins('LEFT JOIN users ON users.id = follow_ups.assigned_to_id')
                                       .group('COALESCE(users.name, \'Unassigned\')')
                                       .count
      end
    end
  end
end


