class Marker < ApplicationRecord
  
  belongs_to :product, optional: true
  validates_presence_of :latitude, :longitude, :comment
  
end
