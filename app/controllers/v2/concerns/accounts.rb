# app/controllers/v2/concerns/cities.rb
module V2
  module Concerns
    module Accounts
      extend ActiveSupport::Concern

      def default_accounts_report(model_name, ransack_object)
        model = model_name.constantize

        @model_details = ransack_object.result
          .left_outer_joins(:payments)
          .group("#{model.table_name}.title")
          .select(
            "#{model.table_name}.title AS title,
            COALESCE(SUM(payments.credit), 0) AS total_credit,
            COALESCE(SUM(payments.debit), 0) AS total_debit,
            (COALESCE(SUM(payments.credit), 0) - COALESCE(SUM(payments.debit), 0)) AS balance"
          )
          .map do |record|
            {
              title: record.title,
              balance: record.balance.to_f.round(2)
            }
          end
      end
    end
  end
end
