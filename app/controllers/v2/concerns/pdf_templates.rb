# app/controllers/v2/concerns/cities.rb
module V2
  module Concerns
    module PdfTemplates
      extend ActiveSupport::Concern

      def default_pdf_templates_report(model_name, ransack_object)
        @model_details = ransack_object.result
                    # .left_outer_joins(:contacts)
                    .group(:title)
                    .count

      end
    end
  end
end
