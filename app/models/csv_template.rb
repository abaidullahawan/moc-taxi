class CsvTemplate < ApplicationRecord
  acts_as_paranoid
  validates :title, :table_name, :method_name, presence: true
  has_paper_trail ignore: [:updated_at]
end
  