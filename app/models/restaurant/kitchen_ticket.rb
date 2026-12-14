# frozen_string_literal: true

module Restaurant
  # A KOT: the lines sent to the kitchen together (Restaurant::SendToKitchen).
  # Numbered 1, 2, 3 ... within its order, so a ticket printed for items added
  # later reads "KOT 2" and carries only those items.
  class KitchenTicket < ApplicationRecord
    belongs_to :order, inverse_of: :kitchen_tickets
    has_many :items, -> { order(:id) }, class_name: 'Restaurant::OrderItem', inverse_of: :kitchen_ticket,
                                        dependent: :nullify

    validates :number, presence: true, uniqueness: { scope: :order_id }

    # The kitchen's next step for the whole ticket: the one its least advanced
    # line takes (sent -> preparing -> ready -> served), or nil once every
    # line is served or voided.
    def next_status
      flow = OrderItem::KITCHEN_FLOW.keys
      behind = items.map(&:kitchen_status).select { |status| flow.include?(status) }.min_by { |status| flow.index(status) }
      behind && OrderItem::KITCHEN_FLOW[behind]
    end

    def printed_by
      User.find_by(id: printed_by_id) if printed_by_id
    end
  end
end
