# app/controllers/v2/concerns/cities.rb
module V2
  module Concerns
    module Payments
      extend ActiveSupport::Concern

      def default_payments_report(model_name, ransack_object)
        @model_details = {}

        # Fetch actual records, not just IDs
        records = ransack_object.result(distinct: true)

        records.each do |record|
          account_name = record.account&.title
          amount = record.amount.to_f

          # Aggregate by account (in case there are multiple payments per account)
          @model_details[account_name] ||= 0
          @model_details[account_name] += amount if account_name
        end

        @model_details
      end

    end
  end
end
