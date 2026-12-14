class ClientStatus < ApplicationRecord
  acts_as_paranoid
  has_paper_trail ignore: [:updated_at]
  has_many :leads
  validates :title, presence: true
  validates :code, uniqueness: true, allow_nil: true
end

