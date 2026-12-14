# frozen_string_literal: true

module Restaurant
  # The kitchen screen: every ticket with lines still in the kitchen's hands,
  # oldest first, each line moved on sent -> preparing -> ready -> served.
  # The board refreshes itself (restaurant.js fetches ?board=1 every few
  # seconds and swaps it in).
  class KitchenController < BaseController
    before_action :require_can_update, only: %i[advance advance_ticket]

    def index
      @tickets = KitchenTicket.where(id: OrderItem.in_kitchen.select(:kitchen_ticket_id))
                              .includes(order: :table, items: :product)
                              .order(:printed_at, :id).to_a
      render partial: 'board', locals: { tickets: @tickets } if params[:board].present?
    end

    def advance
      item = OrderItem.find(params[:id])
      status = item.next_kitchen_status
      raise Restaurant::Error, "#{item.product.title} is #{item.kitchen_status}" unless status

      item.update!(kitchen_status: status)
      redirect_to restaurant_kitchen_path
    end

    # The whole ticket one step on (KitchenTicket#next_status): every line
    # still behind that step is brought up to it, the others are left alone.
    def advance_ticket
      ticket = KitchenTicket.includes(:items).find(params[:id])
      status = ticket.next_status
      raise Restaurant::Error, "KOT #{ticket.number} is already served" unless status

      flow = OrderItem::KITCHEN_FLOW.keys + [OrderItem::KITCHEN_FLOW.values.last]
      behind = flow.take(flow.index(status))
      ticket.items.select { |item| behind.include?(item.kitchen_status) }.each { |item| item.update!(kitchen_status: status) }
      redirect_to restaurant_kitchen_path
    end
  end
end
