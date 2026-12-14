# frozen_string_literal: true

# Query layer for the Sale of the Day screen: the Sales Invoices list's "Sale of
# the day" tab (V2::Zerobase::SalesInvoicesController#index), and the legacy
# pos/purchase_sale_details#index with ?sale=true.
#
# Reads the split sales tables (sales, sale_items, sale_returns). The legacy
# vouchers are copied into them by VoucherSplit::Backfill, so the day's figures
# come from one place whichever screen shows them.
#
# Mirrors PurchaseSummaryAnalytics — same period handling, same "no figure is
# computed in a template" rule, same shape of return value (a Hash of plain
# floats and arrays, never an AR relation the view might re-query).
#
# The question this screen answers is narrower than the summary screens': not
# "how are we trading this month" but "what happened in the shop today, and can
# I find the voucher behind any number on the page":
#
#   what did the day take, and how does that sit against yesterday?
#   when were we busy, and when was the shop dead?
#   what sold, and which categories carried it?
#   which till or bank did the money land in?
#
# Everything here is scoped to ONE day. The page's own ransack filters still
# drive the voucher table below; these aggregates deliberately ignore them, so
# the day's totals stay the day's totals while the user filters the rows.
#
# DIMENSIONS DELIBERATELY NOT BUILT (doc/design.md, "Don't render a dimension
# the data doesn't have"):
#
#   * Payment method. The voucher's payment_method is an integer column
#     with no enum on the model and no writer on either sale form, so it is
#     NULL on every sale row. `account` is the dimension the money actually
#     moves through, and that is what #tender renders.
#   * Tax. There is no tax column on a voucher; GST is per line item and only
#     populated on with_gst tenants. #gst returns 0.0 elsewhere and the view
#     drops the row rather than printing a zero that reads as "no tax due".
module SaleOfDayAnalytics
  extend ActiveSupport::Concern

  # kind is an integer enum (Sale = 0). Comparing the column against the string
  # 'Sale' makes MySQL coerce it to 0 by accident rather than by design, so
  # every scope is built through the enum name.
  SALE = 'Sale'
  SALE_RETURN = 'SaleReturn'

  # Till / cash accounts, matched case-insensitively. A voucher booked to one of
  # these is counter trade; anything else is a named bank or credit account.
  CASH_ACCOUNT_TITLES = ['company cash', 'cash', 'cash in hand', 'cash account'].freeze

  # The trading window the Hourly Sales panel draws. Hours outside it are still
  # summed — the panel widens to include any hour that actually took money — but
  # an empty day renders this rather than a single flat bar at midnight.
  DEFAULT_TRADING_HOURS = (9..20).freeze

  private

  # Single entry point from the controller. Sets one ivar per panel so a panel
  # that is never rendered still costs nothing to reason about, and so a view
  # can test `@sale_of_day.present?` to decide whether the analytics band
  # renders at all (the PDF and CSV branches skip this method entirely).
  def load_sale_of_day_analytics!
    date, range, previous = sale_of_day_period

    @sale_of_day_date = date
    @sale_of_day_previous_date = date - 7.days
    @sale_of_day = sale_of_day_headline(range, previous)
    @sale_of_day_hourly = sale_of_day_hourly(range, previous)
    @sale_of_day_categories = sale_of_day_categories(range, previous)
    @sale_of_day_tender = sale_of_day_tender(range)
    @sale_of_day_products = sale_of_day_products(range, previous)
    @sale_of_day_customers = sale_of_day_customers(range)
  end

  # ── period ────────────────────────────────────────────────────────────────

  # One day, and the same day a week earlier.
  #
  # Yesterday is the wrong comparison for a shop: Saturday against Friday reads
  # as a collapse when it is just the weekend. Same weekday last week is the
  # comparison a shopkeeper actually makes, and it is what the delta says.
  def sale_of_day_period
    date = parse_sale_of_day_date(params[:date]) || Date.current

    [date, date.all_day, (date - 7.days).all_day]
  end

  def parse_sale_of_day_date(value)
    return nil if value.blank?

    Date.parse(value.to_s)
  rescue ArgumentError, TypeError
    nil
  end

  def sale_of_day_scope(range)
    Sale.where(kind: SALE, created_at: range)
  end

  def sale_of_day_item_scope(range)
    SaleItem
      .joins(:sale)
      .where(sales: { kind: Sale.kinds[SALE], created_at: range, deleted_at: nil })
  end

  # ── headline ──────────────────────────────────────────────────────────────

  # The six figures in the summary strip, each with its counterpart a week ago
  # so the view can render a delta without a second round trip.
  def sale_of_day_headline(range, previous)
    current = sale_of_day_scope(range)
    prior   = sale_of_day_scope(previous)

    gross      = current.sum(:total_bill).to_f
    prev_gross = prior.sum(:total_bill).to_f
    discount   = current.sum(:discount_price).to_f
    orders     = current.count
    prev_orders = prior.count

    units      = sale_of_day_item_scope(range).sum(:quantity).to_f
    prev_units = sale_of_day_item_scope(previous).sum(:quantity).to_f

    # Returns are their own table, not a negative sale, so they are a separate
    # query rather than a sign test on total_bill.
    refunds = SaleReturn
      .where(kind: SALE_RETURN, created_at: range)
      .sum(:total_bill).to_f

    net = gross - discount - refunds
    prev_net = prev_gross - prior.sum(:discount_price).to_f

    {
      gross: gross,
      gross_prev: prev_gross,
      net: net,
      net_prev: prev_net,
      discount: discount,
      refunds: refunds,
      gst: sale_of_day_gst(range),
      orders: orders,
      orders_prev: prev_orders,
      units: units,
      units_prev: prev_units,
      average_order: orders.positive? ? gross / orders : 0.0,
      average_order_prev: prev_orders.positive? ? prev_gross / prev_orders : 0.0,
      customers: current.distinct.count(:sys_user_id),
      customers_prev: prior.distinct.count(:sys_user_id),
      # What is still owed on today's vouchers. On a cash counter this is 0 and
      # the view says so; on a credit book it is the number that matters most.
      outstanding: gross - discount - current.sum(:amount).to_f
    }
  end

  # gst_amount is only written on with_gst tenants. A tenant that does not
  # charge GST gets 0.0 here and the view omits the row entirely, rather than
  # printing a zero that reads as "no tax was due on today's trade".
  def sale_of_day_gst(range)
    sale_of_day_item_scope(range).sum(:gst_amount).to_f
  end

  # ── intraday series ───────────────────────────────────────────────────────

  # Revenue per hour for the day and its comparison day, on one shared set of
  # hour buckets so the two lines are directly readable against each other.
  #
  # The window spans every hour that took money on EITHER day, widened to the
  # default trading hours, so a late Saturday does not silently truncate the
  # Friday line it is being compared against.
  def sale_of_day_hourly(range, previous)
    today = sale_of_day_hour_totals(range)
    prior = sale_of_day_hour_totals(previous)

    traded = (today.keys + prior.keys).uniq
    hours =
      if traded.empty?
        DEFAULT_TRADING_HOURS.to_a
      else
        ([traded.min, DEFAULT_TRADING_HOURS.first].min..[traded.max, DEFAULT_TRADING_HOURS.last].max).to_a
      end

    series = hours.map do |hour|
      { hour: hour,
        revenue: today[hour] ? today[hour][:revenue] : 0.0,
        orders: today[hour] ? today[hour][:orders] : 0,
        units: today[hour] ? today[hour][:units] : 0.0,
        previous: prior[hour] ? prior[hour][:revenue] : 0.0 }
    end

    traded_today = series.select { |row| row[:revenue].positive? }

    # The slowest hour is the quietest hour of the trading day, including hours
    # that took nothing — an hour with no sales is exactly the answer to "when
    # was the shop dead", so it must not be filtered out the way the peak
    # filters out untraded hours. Bounded by the hours that actually traded, so
    # a shop that shuts at 17:00 is not reported as "slowest at 20:00".
    open_hours =
      if traded_today.any?
        first = traded_today.first[:hour]
        last  = traded_today.last[:hour]
        series.select { |row| row[:hour].between?(first, last) }
      else
        []
      end

    { series: series,
      peak: traded_today.max_by { |row| row[:revenue] },
      trough: open_hours.min_by { |row| row[:revenue] },
      max: series.map { |row| [row[:revenue], row[:previous]].max }.max.to_f }
  end

  # One grouped query per day rather than 24 — HOUR() on an indexed created_at
  # range is a single scan.
  def sale_of_day_hour_totals(range)
    revenue = sale_of_day_scope(range)
      .group(Arel.sql('HOUR(sales.created_at)'))
      .pluck(
        Arel.sql('HOUR(sales.created_at)'),
        Arel.sql('SUM(sales.total_bill)'),
        Arel.sql('COUNT(sales.id)')
      )

    units = sale_of_day_item_scope(range)
      .group(Arel.sql('HOUR(sales.created_at)'))
      .sum(:quantity)

    revenue.each_with_object({}) do |(hour, total, count), acc|
      acc[hour.to_i] = {
        revenue: total.to_f,
        orders: count.to_i,
        units: units[hour.to_i].to_f
      }
    end
  end

  # ── breakdown ─────────────────────────────────────────────────────────────

  # Revenue by product category, ranked, with the same figure a week ago so the
  # view can show which categories moved.
  def sale_of_day_categories(range, previous, limit: 6)
    prior = sale_of_day_category_totals(previous).index_by { |row| row[:id] }
    rows  = sale_of_day_category_totals(range)
    total = rows.sum { |row| row[:revenue] }

    rows.first(limit).map do |row|
      row.merge(
        share: total.positive? ? (row[:revenue] / total) * 100 : 0.0,
        previous: prior[row[:id]]&.dig(:revenue) || 0.0
      )
    end
  end

  def sale_of_day_category_totals(range)
    sale_of_day_item_scope(range)
      .joins(product: :product_category)
      .group('product_categories.id', 'product_categories.title')
      .pluck(
        Arel.sql('product_categories.id'),
        Arel.sql('product_categories.title'),
        Arel.sql('SUM(sale_items.total_sale_price)'),
        Arel.sql('SUM(sale_items.quantity)')
      )
      .map { |id, title, revenue, units|
        { id: id, name: title.presence || 'Uncategorised',
          revenue: revenue.to_f, units: units.to_f }
      }
      .sort_by { |row| -row[:revenue] }
  end

  # Where the money landed. This is the honest stand-in for "payment method":
  # every voucher posts to an account, and that account is either a till or a
  # named bank. Credit is not an account — it is the unpaid remainder — so it
  # is derived rather than grouped, and only appears when something is owed.
  def sale_of_day_tender(range)
    rows = sale_of_day_scope(range)
      .left_joins(:account)
      .group('accounts.id', 'accounts.title')
      .pluck(
        Arel.sql('accounts.id'),
        Arel.sql('accounts.title'),
        Arel.sql('COUNT(sales.id)'),
        Arel.sql('SUM(sales.amount)')
      )
      .map { |id, title, count, received|
        name = title.presence || 'Unassigned'
        { id: id,
          name: name,
          cash: CASH_ACCOUNT_TITLES.include?(name.downcase),
          orders: count.to_i,
          amount: received.to_f }
      }
      .reject { |row| row[:amount].zero? && row[:orders].zero? }
      .sort_by { |row| -row[:amount] }

    outstanding = sale_of_day_scope(range).sum(:total_bill).to_f -
                  sale_of_day_scope(range).sum(:discount_price).to_f -
                  sale_of_day_scope(range).sum(:amount).to_f

    if outstanding.round(2).positive?
      rows << { id: nil, name: 'On credit', cash: false, credit: true,
                orders: sale_of_day_scope(range)
                  .where('total_bill - COALESCE(discount_price,0) - COALESCE(amount,0) > 0').count,
                amount: outstanding }
    end

    total = rows.sum { |row| row[:amount] }
    rows.map { |row| row.merge(share: total.positive? ? (row[:amount] / total) * 100 : 0.0) }
  end

  # ── products ──────────────────────────────────────────────────────────────

  def sale_of_day_products(range, previous, limit: 8)
    prior = sale_of_day_product_totals(previous).index_by { |row| row[:id] }
    rows  = sale_of_day_product_totals(range)
    total = rows.sum { |row| row[:revenue] }

    rows.first(limit).map do |row|
      row.merge(
        share: total.positive? ? (row[:revenue] / total) * 100 : 0.0,
        average_price: row[:units].positive? ? row[:revenue] / row[:units] : 0.0,
        previous: prior[row[:id]]&.dig(:revenue) || 0.0
      )
    end
  end

  def sale_of_day_product_totals(range)
    sale_of_day_item_scope(range)
      .joins(:product)
      .group('products.id', 'products.title', 'products.code')
      .pluck(
        Arel.sql('products.id'),
        Arel.sql('products.title'),
        Arel.sql('products.code'),
        Arel.sql('SUM(sale_items.quantity)'),
        Arel.sql('SUM(sale_items.total_sale_price)')
      )
      .map { |id, title, code, units, revenue|
        { id: id, name: title, code: code, units: units.to_f, revenue: revenue.to_f }
      }
      .sort_by { |row| -row[:revenue] }
  end

  # ── customers ─────────────────────────────────────────────────────────────

  # New vs returning, decided by whether the customer had ever bought before
  # this day — not by account creation date, which is set when a walk-in is
  # first written down and says nothing about trading history.
  def sale_of_day_customers(range)
    ids = sale_of_day_scope(range).distinct.pluck(:sys_user_id).compact
    return { total: 0, new: 0, returning: 0, revenue_per: 0.0, top: [] } if ids.empty?

    seen_before = Sale
      .where(kind: SALE, sys_user_id: ids)
      .where('sales.created_at < ?', range.first)
      .distinct.pluck(:sys_user_id)

    revenue = sale_of_day_scope(range).sum(:total_bill).to_f

    top = sale_of_day_scope(range)
      .joins(:sys_user)
      .group('sys_users.id', 'sys_users.name')
      .pluck(
        Arel.sql('sys_users.id'),
        Arel.sql('sys_users.name'),
        Arel.sql('COUNT(sales.id)'),
        Arel.sql('SUM(sales.total_bill)')
      )
      .map { |id, name, orders, total|
        { id: id, name: name, orders: orders.to_i, revenue: total.to_f,
          returning: seen_before.include?(id) }
      }
      .sort_by { |row| -row[:revenue] }
      .first(5)

    { total: ids.size,
      new: ids.size - seen_before.size,
      returning: seen_before.size,
      revenue_per: ids.size.positive? ? revenue / ids.size : 0.0,
      top: top }
  end
end
