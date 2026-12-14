# frozen_string_literal: true

module Restaurant
  # Starts an order: at a free table (dine-in), or with no table for takeaway
  # and delivery. A table's order starts with its area's service charge and the
  # table's own discount; both stay on the order however the area or table is
  # changed later. A delivery starts with Restaurant settings' delivery charge.
  # It belongs to the restaurant's current opening, and its
  # business date is that opening's; with the restaurant closed, the order
  # opens it (OpenRestaurant, auto).
  #
  #   Restaurant::OpenOrder.call(table: table, user: current_user)
  #   Restaurant::OpenOrder.call(order_type: 'takeaway', user: current_user, customer: sys_user)
  class OpenOrder
    ATTEMPTS = 3

    def self.call(...)
      new(...).call
    end

    def initialize(user:, table: nil, order_type: nil, customer: nil, waiter: nil, notes: nil)
      @user = user
      @table = table
      @order_type = (order_type.presence || (table ? 'dine_in' : 'takeaway')).to_s
      @customer = customer
      @waiter = waiter
      @notes = notes
    end

    def call
      validate_request!
      attempts = 0
      begin
        attempts += 1
        ApplicationRecord.transaction { open_order }
      rescue ActiveRecord::RecordNotUnique => e
        raise Error, "#{@table.name} already has an open order" if e.message.include?('open_table_id')
        # Another till took this daily number between our read and our insert.
        retry if attempts < ATTEMPTS
        raise
      end
    end

    private

    def validate_request!
      raise Error, "Unknown order type #{@order_type}" unless Order.order_types.key?(@order_type)
      raise Error, 'Pick a table for a dine-in order' if @order_type == 'dine_in' && @table.nil?
      raise Error, "#{@table.name} is not in use" if @table && !@table.active?
    end

    def open_order
      if @table
        # Serialises two tills opening the same table; the second one finds the
        # first one's order and is refused by the validation.
        @table.lock!
        raise Error, "#{@table.name} already has an open order" if @table.open_order.present?
      end

      opening = OpenRestaurant.call(user: @user, auto: true)
      day = opening.business_date
      order = Order.new(table: @table, order_type: @order_type, customer: @customer, waiter: @waiter,
                        notes: @notes.presence, status: 'open', business_date: day, opening: opening,
                        daily_number: Order.next_daily_number(day), opened_at: Time.current,
                        opened_by_id: @user&.id)
      order.take_table_charges(@table) if @table
      order.delivery_charge = Settings.for.delivery_charge if order.delivery?
      order.save!
      order
    end
  end
end
