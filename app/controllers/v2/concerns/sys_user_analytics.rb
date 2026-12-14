# frozen_string_literal: true

module V2
  module Concerns
    module SysUserAnalytics
      extend ActiveSupport::Concern

      private

      def sys_user_analytics_payload(request_params)
        V2::Analytics::CreditDebitPayload.call(
          # From the user's history limit on (HistoryAccess), opening on the
          # balance brought forward to it.
          relation: within_history_rows(LedgerBook.where(sys_user_id: @model_object.id)),
          opening_balance: sys_user_history_opening_balance,
          request_params: request_params
        )
      end

      # The party's opening balance, or with a history limit the stored
      # running balance of their last entry before it.
      def sys_user_history_opening_balance
        opening = @model_object.opening_balance.to_f
        return opening if history_floor.nil?

        LedgerBook.where(sys_user_id: @model_object.id).where(LedgerBook.arel_table[:created_at].lt(history_floor))
                  .order(created_at: :desc, id: :desc).pick(:balance)&.to_f || opening
      end
    end
  end
end
