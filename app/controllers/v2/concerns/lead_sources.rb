# app/controllers/v2/concerns/lead_source.rb
module V2
  module Concerns
    module LeadSources
      extend ActiveSupport::Concern

      def default_lead_sources_report(model_name, ransack_object)
        @model_details = ransack_object.result
                    .group(:title)
                    .count

      end
    end
  end
end
