class PurchaseSaleHotelDetail < ApplicationRecord
  belongs_to :purchase_sale_detail, inverse_of: :purchase_sale_hotel_details

  CITY_CHOICES = {
    "makkah" => "Makkah",
    "madinah" => "Medinah",
    "other" => "Other"
  }.freeze

  before_validation :normalize_city

  validates :city, inclusion: { in: CITY_CHOICES.keys }, if: -> { details.present? }

  def city_label
    CITY_CHOICES[city] || city.to_s.humanize
  end

  private

  def normalize_city
    return if details.blank?

    key = city.to_s.strip.downcase
    self.city = CITY_CHOICES.key?(key) ? key : "makkah"
  end
end