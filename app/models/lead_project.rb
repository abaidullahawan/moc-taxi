class LeadProject < ApplicationRecord
  acts_as_paranoid
  has_paper_trail ignore: [:updated_at]
  
  has_many :leads
  has_many :pools

  validates :title, presence: true
  validates :code, uniqueness: true, allow_nil: true
end

