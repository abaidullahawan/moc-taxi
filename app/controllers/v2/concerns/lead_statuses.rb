# app/controllers/v2/concerns/lead_status.rb
module V2
  module Concerns
    module LeadStatuses
      extend ActiveSupport::Concern

      def default_lead_statuses_report(model_name, ransack_object)
        @model_details = ransack_object.result
                    .group(:title)
                    .count

      end
    end
  end
end
