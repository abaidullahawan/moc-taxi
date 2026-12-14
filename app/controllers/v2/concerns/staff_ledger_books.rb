# frozen_string_literal: true

module V2
  module Concerns
    module StaffLedgerBooks
      extend ActiveSupport::Concern

      VARIANT_FILTERS = {
        "staff_ledger_book_report_(credit_only)" => ->(rel) { rel.where("credit > 0") },
        "staff_ledger_book_report_(debit_only)" => ->(rel) { rel.where("debit > 0") },
        "staff_ledger_book_report_(with_comments)" => ->(rel) { rel.where.not(comment: [nil, ""]) }
      }.freeze

      included do
        VARIANT_FILTERS.each do |method_name, filter_proc|
          define_method(method_name) do |model_name, ransack_object|
            base = ransack_object.result(distinct: true)
            staff_ledger_book_aggregate_by_account(filter_proc.call(base))
          end
        end
      end

      def default_staff_ledger_books_report(_model_name, ransack_object)
        staff_ledger_book_aggregate_by_account(ransack_object.result(distinct: true))
      end

      private

      def staff_ledger_book_aggregate_by_account(records)
        @model_details = {}
        records.each do |record|
          account_name = record.staff&.name
          balance = record.balance.to_f
          @model_details[account_name] ||= 0
          @model_details[account_name] += balance if account_name
        end
        @model_details
      end
    end
  end
end
