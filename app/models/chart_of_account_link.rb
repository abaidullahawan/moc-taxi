class ChartOfAccountLink < ApplicationRecord
  belongs_to :chartable, polymorphic: true
  belongs_to :chart_of_account
end
