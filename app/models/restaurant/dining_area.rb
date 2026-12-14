# frozen_string_literal: true

module Restaurant
  # A part of the floor (Hall, Family, Rooftop ...). An order opened at one of
  # its tables starts with the area's service charge.
  class DiningArea < ApplicationRecord
    enum service_charge_type: { fixed: 0, percent: 1 }, _prefix: :service_charge

    has_many :tables, -> { order(:sort_order, :id) }, inverse_of: :dining_area, dependent: :restrict_with_error

    validates :name, presence: true, uniqueness: { case_sensitive: false }
    validates :service_charge_value, numericality: { greater_than_or_equal_to: 0 }
    validates :service_charge_value, numericality: { less_than_or_equal_to: 100 }, if: :service_charge_percent?

    has_paper_trail ignore: [:updated_at]

    scope :active, -> { where(active: true) }
    scope :ordered, -> { order(:sort_order, :id) }

    def service_charge_label
      return '—' if service_charge_value.to_d.zero?

      service_charge_percent? ? "#{service_charge_value.to_d.to_s('F')}%" : service_charge_value.to_d.to_s('F')
    end
  end
end
