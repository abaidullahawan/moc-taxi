# app/controllers/v2/concerns/cities.rb
module V2
  module Concerns
    module PdfTemplateElements
      extend ActiveSupport::Concern

      def default_pdf_template_elements_report(model_name, ransack_object)
        @model_details = ransack_object.result
                    # .left_outer_joins(:contacts)
                    .group(:title)
                    .count

      end
    end
  end
end
