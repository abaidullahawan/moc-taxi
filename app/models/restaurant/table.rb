# frozen_string_literal: true

module Restaurant
  # A table on the floor. It is free until an order is opened at it, and free
  # again once that order is billed, cancelled or moved away. Only one open
  # order per table: see Order (validation) and restaurant_orders.open_table_id
  # (unique index).
  class Table < ApplicationRecord
    enum discount_type: { fixed: 0, percent: 1 }, _prefix: :discount

    belongs_to :dining_area, inverse_of: :tables
    has_many :orders, inverse_of: :table, dependent: :restrict_with_error
    has_one :open_order, -> { open }, class_name: 'Restaurant::Order', inverse_of: :table

    validates :name, presence: true, uniqueness: { scope: :dining_area_id, case_sensitive: false }
    validates :seats, numericality: { only_integer: true, greater_than: 0 }, allow_nil: true
    validates :discount_value, numericality: { greater_than_or_equal_to: 0 }
    validates :discount_value, numericality: { less_than_or_equal_to: 100 }, if: :discount_percent?

    has_paper_trail ignore: [:updated_at]

    scope :active, -> { where(active: true) }
    scope :ordered, -> { order(:sort_order, :id) }

    def free?
      open_order.nil?
    end

    def label
      "#{dining_area&.name} · #{name}"
    end
  end
end
