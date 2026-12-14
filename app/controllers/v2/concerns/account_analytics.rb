# frozen_string_literal: true

module V2
  module Concerns
    module AccountAnalytics
      extend ActiveSupport::Concern

      private

      def account_analytics_payload(request_params)
        V2::Analytics::CreditDebitPayload.call(
          # From the user's history limit on (HistoryAccess), opening on the
          # account's running balance before it.
          relation: within_history_rows(Payment.where(account_id: @model_object.id)),
          opening_balance: account_history_opening_balance,
          request_params: request_params
        )
      end

      # 0, or with a history limit the stored running balance (amount) of the
      # account's last payment before it.
      def account_history_opening_balance
        return 0.0 if history_floor.nil?

        Payment.where(account_id: @model_object.id).where(Payment.arel_table[:created_at].lt(history_floor))
               .order(created_at: :desc, id: :desc).pick(:amount).to_f
      end
    end
  end
end
