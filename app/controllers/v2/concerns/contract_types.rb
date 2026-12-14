module V2
  module Concerns
    module ContractTypes
      extend ActiveSupport::Concern

      # Must match normalize_title("Default Contract Types Report") => default_contract_types_report
      # Count contracts per type name; COUNT(contracts.id) is 0 when a type has no contracts.
      def default_contract_types_report(model_name, ransack_object)
        @model_details = ransack_object.result
                    .left_outer_joins(:contracts)
                    .group('contract_types.name')
                    .count('contracts.id')
      end
    end
  end
end
