class PurchaseSaleHotelDetail < ApplicationRecord
  belongs_to :purchase_sale_detail, inverse_of: :purchase_sale_hotel_details

  CITY_CHOICES = {
    "makkah" => "Makkah",
    "madinah" => "Medinah",
    "other" => "Other"
  }.freeze

  validates :city, inclusion: { in: CITY_CHOICES.keys }

  def city_label
    CITY_CHOICES[city] || city.to_s.humanize
  end
end