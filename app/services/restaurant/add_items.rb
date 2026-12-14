# frozen_string_literal: true

module Restaurant
  # Adds lines to an open order, or changes the ones the kitchen has not had
  # yet. Each new line takes the product's sale price now (unit_price): a later
  # price change does not reach it.
  #
  #   lines: [{ product_id: 4, quantity: 2, note: 'no onions' },   # a new line
  #           { id: 31, quantity: 3 },                             # an unsent line's new quantity
  #           { id: 32, quantity: 0 }]                             # an unsent line taken off
  #
  # A new line for a product already pending with the same note adds to that
  # line. A line already sent to the kitchen is not changed here: it is voided
  # (Restaurant::VoidItem), which needs a reason and the permission.
  class AddItems
    def self.call(...)
      new(...).call
    end

    def initialize(order:, lines:, user:)
      @order = order
      @lines = Array(lines).map { |line| line.to_h.symbolize_keys }
      @user = user
    end

    # The order's lines that were added or changed.
    def call
      ApplicationRecord.transaction do
        @order.lock!
        raise Error, "Order #{@order.display_number} is #{@order.status}" unless @order.open?

        touched = @lines.filter_map { |line| line[:id].present? ? change_line(line) : add_line(line) }
        @order.items.reset
        touched
      end
    end

    private

    def add_line(line)
      quantity = line[:quantity].to_d
      return if quantity <= 0

      product = Product.find_by(id: line[:product_id]) or raise Error, 'That product no longer exists'
      note = line[:note].to_s.strip.presence
      item = @order.items.pending.find_by(product_id: product.id, note: note)
      if item
        item.update!(quantity: item.quantity + quantity)
      else
        item = @order.items.create!(product: product, quantity: quantity, unit_price: product.sale.to_d,
                                    note: note, added_by_id: @user&.id)
      end
      item
    end

    def change_line(line)
      item = @order.items.find_by(id: line[:id]) or raise Error, 'That line is no longer on the order'
      raise Error, "#{item.product.title} is already with the kitchen: void it instead" unless item.pending?

      quantity = line[:quantity].to_d
      if quantity <= 0
        item.destroy!
        return
      end
      item.note = line[:note].to_s.strip.presence if line.key?(:note)
      item.update!(quantity: quantity)
      item
    end
  end
end
