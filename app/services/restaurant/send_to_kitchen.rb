# frozen_string_literal: true

module Restaurant
  # Sends an order's pending lines to the kitchen on one ticket (KOT), which the
  # till then prints. Only lines not sent before go on it, so a ticket for items
  # added later carries just those. Returns the ticket, or nil when there was
  # nothing to send.
  class SendToKitchen
    def self.call(...)
      new(...).call
    end

    def initialize(order:, user:)
      @order = order
      @user = user
    end

    def call
      ApplicationRecord.transaction do
        @order.lock!
        raise Error, "Order #{@order.display_number} is #{@order.status}" if @order.cancelled?

        pending = @order.items.pending.to_a
        next nil if pending.empty?

        ticket = @order.kitchen_tickets.create!(number: @order.kitchen_tickets.maximum(:number).to_i + 1,
                                                printed_at: Time.current, printed_by_id: @user&.id)
        Restaurant::OrderItem.where(id: pending.map(&:id))
                             .update_all(kitchen_status: Restaurant::OrderItem.kitchen_statuses[:sent],
                                         kitchen_ticket_id: ticket.id, updated_at: Time.current)
        @order.items.reset
        ticket
      end
    end
  end
end
