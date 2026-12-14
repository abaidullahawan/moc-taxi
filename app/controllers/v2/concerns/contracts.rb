module V2
  module Concerns
    module Contracts
      extend ActiveSupport::Concern

      # Contract has no :contracts association (unlike ContractType). Group by related type name.
      def default_contract_report(model_name, ransack_object)
        @model_details = ransack_object.result
                    .joins(:contract_type)
                    .group('contract_types.name')
                    .count
      end
    end
  end
end
