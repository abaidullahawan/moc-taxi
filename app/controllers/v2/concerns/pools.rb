# app/controllers/v2/concerns/pools.rb
module V2
  module Concerns
    module Pools
      extend ActiveSupport::Concern

      # Default report: number of pools grouped by their project.
      def default_pools_report(model_name, ransack_object)
        @model_details = ransack_object.result
                    .left_outer_joins(:lead_project)
                    .group('lead_projects.title')
                    .count
      end

      # Number of team members in each pool.
      def members_count_per_pool(model_name, ransack_object)
        @model_details = ransack_object.result
                    .left_outer_joins(:pool_members)
                    .group('pools.name')
                    .count('pool_members.id')
      end

      # Number of pools per project.
      def pools_per_project(model_name, ransack_object)
        @model_details = ransack_object.result
                    .left_outer_joins(:lead_project)
                    .group('lead_projects.title')
                    .count
      end
    end
  end
end
