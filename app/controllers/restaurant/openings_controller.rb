# frozen_string_literal: true

module Restaurant
  # Restaurant check-in: open and close the restaurant (Restaurant::Opening).
  # The screen shows whether it is open, since when, and the current opening's
  # figures, with Open / Close, Reopen for a closing made by mistake, and the
  # recent openings -- each one opens its Sales summary.
  class OpeningsController < BaseController
    RECENT = 30

    before_action :require_can_create, only: %i[open close]
    before_action :require_can_update, only: :reopen

    def show
      @current = Opening.current
      @reopenable = CloseRestaurant.reopenable unless @current
      @openings = Opening.latest_first.limit(RECENT).to_a
      @figures = figures(@openings.map(&:id))
      @open_orders = Order.open.count
    end

    def open
      opening = OpenRestaurant.call(user: current_user)
      redirect_to restaurant_opening_path, notice: "The restaurant is open (#{opening.opened_at.strftime('%I:%M %p')})."
    end

    def close
      opening = CloseRestaurant.call(user: current_user)
      redirect_to restaurant_opening_path, notice: "The restaurant is closed. Open for #{helpers.rst_duration(opening.length)}."
    end

    def reopen
      CloseRestaurant.reopen(user: current_user)
      redirect_to restaurant_opening_path, notice: 'The restaurant is open again.'
    end

    private

    # { opening id => { bills:, net: } } over the billed orders of each.
    def figures(ids)
      Order.billed.where(opening_id: ids).joins(:sale).group(:opening_id)
           .pluck(:opening_id, Arel.sql('COUNT(*)'), Arel.sql("SUM(#{Report::NET})"))
           .to_h { |id, bills, net| [id, { bills: bills.to_i, net: net.to_d }] }
    end
  end
end
