# app/controllers/v2/concerns/task_types.rb
module V2
  module Concerns
    module TaskTypes
      extend ActiveSupport::Concern

      def default_task_types_report(model_name, ransack_object)
        @model_details = ransack_object.result
                                      .group(:title)
                                      .count
      end
    end
  end
end


