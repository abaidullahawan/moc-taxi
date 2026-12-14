# frozen_string_literal: true

module V2
  module Concerns
    module StaffAnalytics
      extend ActiveSupport::Concern

      private

      def staff_analytics_payload(request_params)
        V2::Analytics::CreditDebitPayload.call(
          relation: StaffLedgerBook.where(staff_id: @model_object.id),
          opening_balance: 0.0,
          request_params: request_params
        )
      end
    end
  end
end
