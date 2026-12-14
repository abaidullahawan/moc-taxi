# frozen_string_literal: true

module Restaurant
  # Opens the restaurant (Restaurant check-in): a new Opening, on today's
  # business date. auto: true is the first order taken while closed
  # (OpenOrder), which opens it rather than being refused -- and, two tills
  # doing so at once, both get the one opening that was saved.
  #
  #   Restaurant::OpenRestaurant.call(user: current_user)
  class OpenRestaurant
    def self.call(...)
      new(...).call
    end

    def initialize(user:, auto: false, at: Time.current)
      @user = user
      @auto = auto
      @at = at
    end

    def call
      current = Opening.current
      return current if current && @auto
      raise Error, "The restaurant is already open (since #{current.opened_at.strftime('%I:%M %p')})" if current

      Opening.create!(business_date: @at.to_date, opened_at: @at, opened_by_id: @user&.id, auto_opened: @auto)
    rescue ActiveRecord::RecordNotUnique
      raise Error, 'The restaurant is already open' unless @auto

      Opening.current
    end
  end
end
