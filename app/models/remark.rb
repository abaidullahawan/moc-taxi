class Remark < ApplicationRecord
  has_one_attached :profile_image
  belongs_to :remarkable, polymorphic: true
end
