# frozen_string_literal: true

module Restaurant
  # Takes a line off an open order. One the kitchen has not had is just
  # removed. One already sent is voided instead -- kept, marked void, with the
  # reason and who did it -- and only by someone allowed to (the restaurant
  # module's delete permission, which the controller passes as allowed:). The
  # line's paper trail is the audit log.
  class VoidItem
    def self.call(...)
      new(...).call
    end

    def initialize(item:, user:, reason: nil, allowed: false)
      @item = item
      @user = user
      @reason = reason.to_s.strip
      @allowed = allowed
    end

    def call
      order = @item.order
      ApplicationRecord.transaction do
        order.lock!
        raise Error, "Order #{order.display_number} is #{order.status}" unless order.open?

        @item.reload
        raise Error, 'That line is already void' if @item.void?
        next @item.destroy! if @item.pending?

        raise Error, 'You are not allowed to void items sent to the kitchen' unless @allowed
        raise Error, 'Give a reason for voiding an item sent to the kitchen' if @reason.blank?

        @item.update!(kitchen_status: 'void', void_reason: @reason, voided_by_id: @user&.id, voided_at: Time.current)
        @item
      end
    end
  end
end
