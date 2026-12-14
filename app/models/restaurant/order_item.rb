# frozen_string_literal: true

module Restaurant
  # A line of an order: a product at the price it had when added (unit_price),
  # and where it stands in the kitchen. A line is pending until a KOT sends it
  # (kitchen_ticket_id, sent), then moves through preparing / ready / served.
  # A line is never deleted once sent: it is voided, with a reason, by someone
  # allowed to (Restaurant::VoidItem); its paper trail keeps who and when.
  class OrderItem < ApplicationRecord
    enum kitchen_status: { pending: 0, sent: 1, preparing: 2, ready: 3, served: 4, void: 5 }

    # The kitchen's next step for a line, and the statuses that are in the
    # kitchen's hands (sent and not yet served or voided).
    KITCHEN_FLOW = { 'sent' => 'preparing', 'preparing' => 'ready', 'ready' => 'served' }.freeze
    IN_KITCHEN = %w[sent preparing ready].freeze

    belongs_to :order, inverse_of: :items
    belongs_to :product, -> { with_deleted }
    belongs_to :kitchen_ticket, optional: true, inverse_of: :items

    validates :quantity, numericality: { greater_than: 0 }
    validates :unit_price, numericality: { greater_than_or_equal_to: 0 }
    validates :void_reason, presence: true, if: :void?

    has_paper_trail ignore: [:updated_at]

    scope :live, -> { where.not(kitchen_status: :void) }
    scope :in_kitchen, -> { where(kitchen_status: IN_KITCHEN) }

    def line_total
      (quantity.to_d * unit_price.to_d).round(2)
    end

    def sent_to_kitchen?
      kitchen_ticket_id.present?
    end

    def next_kitchen_status
      KITCHEN_FLOW[kitchen_status]
    end
  end
end
