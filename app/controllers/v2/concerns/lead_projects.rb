# app/controllers/v2/concerns/lead_projects.rb
module V2
  module Concerns
    module LeadProjects
      extend ActiveSupport::Concern

      def default_lead_projects_report(model_name, ransack_object)
        @model_details = ransack_object.result
                    .group(:title)
                    .count

      end
    end
  end
end
