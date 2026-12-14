# frozen_string_literal: true

module Restaurant
  # Closes the restaurant (Restaurant check-in): the current Opening ends.
  # Refused while any order is still open -- bill it or cancel it first -- so
  # every order of the day is settled inside the day it belongs to. A closing
  # made by mistake can be taken back for REOPEN_WITHIN (#reopen), as long as
  # the restaurant has not been opened again since.
  #
  #   Restaurant::CloseRestaurant.call(user: current_user)
  #   Restaurant::CloseRestaurant.reopen(user: current_user)
  class CloseRestaurant
    REOPEN_WITHIN = 30.minutes

    def self.call(...)
      new(...).call
    end

    # The last opening, if it was closed lately and nothing opened since.
    def self.reopenable
      last = Opening.latest_first.first
      last if last&.closed_at && last.closed_at >= REOPEN_WITHIN.ago
    end

    def self.reopen(user:)
      opening = reopenable or raise Error, 'Too late to reopen: open the restaurant again instead'
      opening.update!(closed_at: nil, closed_by_id: nil)
      opening
    rescue ActiveRecord::RecordNotUnique
      raise Error, 'The restaurant is already open'
    end

    def initialize(user:, at: Time.current)
      @user = user
      @at = at
    end

    def call
      ApplicationRecord.transaction do
        opening = Opening.current or raise Error, 'The restaurant is already closed'
        opening.lock!
        open_orders = Order.open.count
        if open_orders.positive?
          raise Error, "#{open_orders} #{open_orders == 1 ? 'order is' : 'orders are'} still open: bill or cancel " \
                       "#{open_orders == 1 ? 'it' : 'them'} before closing"
        end

        opening.update!(closed_at: @at, closed_by_id: @user&.id)
        opening
      end
    end
  end
end
