# frozen_string_literal: true

module Restaurant
  # A KOT on the thermal layout: the order, table, time, who sent it, and the
  # lines it sent. Opened straight after Send to Kitchen, which prints it and
  # goes back to the order; it can be opened again to reprint.
  class KitchenTicketsController < BaseController
    def show
      @ticket = KitchenTicket.includes(:order, items: :product).find(params[:id])
      @order = @ticket.order
      render layout: 'restaurant_print'
    end
  end
end
