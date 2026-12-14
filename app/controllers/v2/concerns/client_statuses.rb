# app/controllers/v2/concerns/client_status.rb
module V2
  module Concerns
    module ClientStatuses
      extend ActiveSupport::Concern

      def default_client_statuses_report(model_name, ransack_object)
        @model_details = ransack_object.result
                    .group(:title)
                    .count

      end
    end
  end
end
