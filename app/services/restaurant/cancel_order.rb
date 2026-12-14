# frozen_string_literal: true

module Restaurant
  # Cancels an open order by someone allowed to (the restaurant module's
  # delete permission, passed as allowed:), with a reason if one is given. Its
  # live lines are voided ("Order cancelled", and the reason), so the kitchen
  # screen drops them. The table is free again.
  class CancelOrder
    def self.call(...)
      new(...).call
    end

    def initialize(order:, user:, reason:, allowed: false)
      @order = order
      @user = user
      @reason = reason.to_s.strip
      @allowed = allowed
    end

    def call
      raise Error, 'You are not allowed to cancel orders' unless @allowed

      void_reason = ['Order cancelled', @reason.presence].compact.join(': ')
      ApplicationRecord.transaction do
        @order.lock!
        raise Error, "Order #{@order.display_number} is #{@order.status}" unless @order.open?

        now = Time.current
        @order.items.live.each do |item|
          item.update!(kitchen_status: 'void', void_reason: void_reason, voided_by_id: @user&.id, voided_at: now)
        end
        @order.update!(status: 'cancelled', cancel_reason: @reason.presence, closed_at: now, closed_by_id: @user&.id)
        @order
      end
    end
  end
end
