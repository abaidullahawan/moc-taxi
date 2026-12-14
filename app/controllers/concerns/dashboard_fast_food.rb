# frozen_string_literal: true

# Dashboard payload for fast-food tenants running the restaurant module.
#
# A restaurant bills every order into a Sale (Restaurant::BillOrder), so the
# POS money cards and the shared analytics still hold. What they cannot show
# is the service itself: is the place open, how full is the floor, how long
# is the kitchen taking, when is the rush, what sells, who sells it, and what
# leaks away as discounts, cancellations and voided dishes.
#
# Two halves:
#
#   live    the floor and kitchen this minute -- never cached
#   period  Restaurant::Report over the chosen business days, the same
#           figures the Reports screen shows, so the two always agree
#
# Nil when the company has the module switched off (Restaurant::Settings), the
# user's restaurant row is hidden, or the tenant database has no restaurant
# tables yet (migrations run per tenant): the dashboard is then the plain POS
# body.
module DashboardFastFood
  extend ActiveSupport::Concern

  # Restaurant::Report::Period presets, minus Last month: the dashboard is for
  # running the place, the Reports screen is for looking back.
  RESTAURANT_PERIODS = {
    'today'      => 'Today',
    'yesterday'  => 'Yesterday',
    'last_7'     => '7 days',
    'last_30'    => '30 days',
    'this_month' => 'This month'
  }.freeze

  RESTAURANT_DEFAULT_PERIOD = 'today'

  # A ticket the kitchen has held longer than this is flagged on the dashboard.
  KITCHEN_SLOW_MINUTES = 20

  def dashboard_fast_food?
    DashboardHelper::DASHBOARD_SCOPE_BY_SYS_TYPE[pos_setting_sys_type] == 'fast_food'
  end

  def restaurant_dashboard_payload(period)
    return nil unless check_is_hidden_by_module('restaurant')
    return nil unless Restaurant::Order.table_exists? && Restaurant::Opening.table_exists?
    return nil unless Restaurant::Settings.for(@pos_setting || PosSetting.last).enabled?

    period = RESTAURANT_PERIODS.key?(period.to_s) ? period.to_s : RESTAURANT_DEFAULT_PERIOD

    # Bills come in all evening, so the period half is cached for a minute
    # only; the day in the key keeps 'today' from outliving midnight.
    figures = Rails.cache.fetch(
      ['dashboard/fast_food/v2', RequestStore.store[:company_type], period, Date.current.iso8601],
      expires_in: 1.minute
    ) { restaurant_period_payload(period) }

    figures.merge(live: restaurant_live_payload)
  end

  private

  # --- right now ---------------------------------------------------------------

  def restaurant_live_payload
    now = Time.current
    opening = Restaurant::Opening.current
    open_orders = Restaurant::Order.open

    by_type = open_orders.group(:order_type).count
    running = Restaurant::OrderItem.live.joins(:order).merge(open_orders)
                                   .sum(Arel.sql(Restaurant::Report::LINE_VALUE)).to_d

    tables = Restaurant::Table.active
    busy_ids = open_orders.where.not(table_id: nil).distinct.pluck(:table_id)

    in_kitchen = Restaurant::OrderItem.in_kitchen.joins(:order).merge(open_orders)
    kitchen = in_kitchen.group(:kitchen_status).sum(:quantity).transform_values(&:to_d)
    # The oldest ticket still waiting on a dish that is not yet ready.
    waiting_since = Restaurant::KitchenTicket
                    .where(id: in_kitchen.where(kitchen_status: %w[sent preparing]).select(:kitchen_ticket_id))
                    .minimum(:created_at)
    slow = Restaurant::KitchenTicket
           .where(id: in_kitchen.where(kitchen_status: %w[sent preparing]).select(:kitchen_ticket_id))
           .where(created_at: ...(now - KITCHEN_SLOW_MINUTES.minutes)).count

    on_shift = DailyAttendance.where(check_out: nil).where(check_in: (now - 18.hours)..now)

    {
      opening: opening && { since: opening.opened_at, auto: opening.auto_opened, date: opening.business_date },
      last_closed: opening ? nil : Restaurant::Opening.where.not(closed_at: nil).maximum(:closed_at),
      orders: open_orders.count,
      by_type: Restaurant::Order.order_types.keys.to_h { |t| [t, by_type[t].to_i] },
      running: running,
      oldest_order: open_orders.minimum(:opened_at),
      # Not every tenant has had the migration that added guests.
      guests: Restaurant::Order.column_names.include?('guests') ? open_orders.dine_in.sum(:guests).to_i : 0,
      tables: tables.count,
      busy: (busy_ids & tables.pluck(:id)).size,
      kitchen: { sent: kitchen['sent'].to_d, preparing: kitchen['preparing'].to_d, ready: kitchen['ready'].to_d },
      not_sent: Restaurant::OrderItem.pending.joins(:order).merge(open_orders).sum(:quantity).to_d,
      waiting_since: waiting_since,
      slow_tickets: slow,
      on_shift: on_shift.distinct.count(:staff_id)
    }
  end

  # --- the period --------------------------------------------------------------

  def restaurant_period_payload(key)
    period = Restaurant::Report::Period.from_params({ range: key })
    report = Restaurant::Report.new(period)

    dishes = report.dishes

    {
      period: key,
      label: period.label,
      days: period.days,
      totals: report.totals,
      previous: report.previous_totals,
      by_hour: report.by_hour,
      by_type: report.by_type,
      table_time: report.table_time,
      losses: report.losses,
      # Five of each: the dashboard is a glance, the Reports screen has the rest.
      dishes: dishes.first(5),
      dishes_more: [dishes.size - 5, 0].max,
      dish_total: dishes.sum { |d| d[:value] },
      waiters: report.waiters.first(5),
      accounts: report.accounts,
      daily: period.days > 1 ? report.sales_days.map { |d| { date: d[:date], orders: d[:orders], net: d[:net] } } : nil
    }
  end
end
