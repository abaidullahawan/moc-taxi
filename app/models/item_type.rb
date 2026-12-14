class ItemType < ApplicationRecord
  acts_as_paranoid
  validates_uniqueness_of :code
  validates :title, presence: true, uniqueness: { case_sensitive: false }

  has_paper_trail ignore: [:updated_at]
  enum group: %i[Product Item RawProduct]
  has_many :products
  has_many :items
  has_many :raw_product
end
