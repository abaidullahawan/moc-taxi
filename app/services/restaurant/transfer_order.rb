# frozen_string_literal: true

module Restaurant
  # Moves an open order to another table. To a free table the order simply moves
  # (its number, lines, tickets and charges go with it). To a table with an open
  # order of its own, the two are merged into that one: the lines and kitchen
  # tickets move across (tickets renumbered after the target's own), and the
  # moved order is closed as cancelled, pointing at the order it went into
  # (merged_into). Returns the order the guests are now on.
  class TransferOrder
    def self.call(...)
      new(...).call
    end

    def initialize(order:, to_table:, user:)
      @order = order
      @to_table = to_table
      @user = user
    end

    def call
      ApplicationRecord.transaction do
        lock_tables!
        @order.lock!
        raise Error, "Order #{@order.display_number} is #{@order.status}" unless @order.open?
        raise Error, "#{@to_table.name} is not in use" unless @to_table.active?
        raise Error, 'The order is already at that table' if @order.table_id == @to_table.id

        target = Order.open.find_by(table_id: @to_table.id)
        target ? merge_into(target.lock!) : move
      end
    end

    private

    # Both tables, in id order so two transfers between the same pair cannot
    # wait on each other.
    def lock_tables!
      ids = [@order.table_id, @to_table.id].compact.uniq.sort
      Table.where(id: ids).order(:id).lock.to_a
    end

    def move
      @order.update!(table: @to_table, order_type: 'dine_in')
      @order
    end

    def merge_into(target)
      next_number = target.kitchen_tickets.maximum(:number).to_i
      @order.kitchen_tickets.reorder(:number).each do |ticket|
        next_number += 1
        ticket.update!(order: target, number: next_number)
      end
      Restaurant::OrderItem.where(order_id: @order.id).update_all(order_id: target.id, updated_at: Time.current)

      target.customer ||= @order.customer
      target.waiter ||= @order.waiter
      target.notes = [target.notes, @order.notes].compact_blank.join("\n").presence
      target.save!

      @order.update!(status: 'cancelled', merged_into: target, closed_at: Time.current, closed_by_id: @user&.id,
                     cancel_reason: "Merged into order #{target.display_number}")
      target.items.reset
      target.kitchen_tickets.reset
      target
    end
  end
end
