# frozen_string_literal: true

# Query layer for the Inventory Summary screen (inventory_summary#index).
#
# Inventory is the odd one out among the summary screens. Sales, Purchase and
# Expense all measure a *flow* over a period — money that moved between two
# dates. Stock is a *position*: what is on the shelf right now. "Stock in
# September" is not a meaningful quantity the way "September sales" is.
#
# So this screen reads both ways, and is explicit about which is which:
#
#   position  — value on hand, cover, what is short. No period. Always current.
#   flow      — units in and out, over the selected period.
#
# The period selector governs the flow figures only; the position figures are
# labelled "as of today" so the two are never confused.
#
# The questions:
#   how much capital is sitting in stock, and what is it worth on sale?
#   what is about to run out?
#   what is not moving — dead capital on a shelf?
#   how fast is stock turning?
module InventorySummaryAnalytics
  extend ActiveSupport::Concern

  # Reorder thresholds. A single global number would be wrong for a business
  # selling both salt and cardamom, so "low" is defined against the product's
  # own recent outflow: less than this many days of cover left.
  LOW_STOCK_DAYS = 14
  # Cover is computed over a trailing window rather than the selected period,
  # so switching to "Today" does not make every product look like it has
  # infinite cover.
  DEMAND_WINDOW_DAYS = 60

  private

  def inventory_summary_period
    today = Date.current

    case params[:period]
    when 'today'   then range = today.all_day
    when 'week'    then range = today.all_week
    when 'quarter' then range = today.all_quarter
    when 'year'    then range = today.all_year
    when 'custom'
      from = parse_inventory_date(params[:from]) || today.beginning_of_month
      to   = parse_inventory_date(params[:to])   || today
      range = from.beginning_of_day..to.end_of_day
    else
      range = today.all_month
    end

    starts_at = range.first.to_time
    ends_at   = range.last.to_time

    partial = range.last.to_date > today
    ends_at = today.end_of_day.to_time if partial

    span = ends_at - starts_at
    previous = (starts_at - span - 1.second)..(starts_at - 1.second)

    [starts_at..ends_at, previous, inventory_period_label(starts_at..ends_at), partial]
  end

  def parse_inventory_date(value)
    return nil if value.blank?

    Date.parse(value)
  rescue ArgumentError, TypeError
    nil
  end

  def inventory_period_label(range)
    from = range.first.to_date
    to   = range.last.to_date

    return from.strftime('%-d %B %Y') if from == to
    return "#{from.strftime('%-d')}–#{to.strftime('%-d %B %Y')}" if from.month == to.month && from.year == to.year

    "#{from.strftime('%-d %b %Y')} – #{to.strftime('%-d %b %Y')}"
  end

  # Every product with a stock row, joined to its category, with cover and
  # status computed. This is the spine of the screen — the panels below are
  # all views over it, so they cannot disagree with each other.
  def inventory_summary_products
    demand = inventory_recent_demand

    ProductStock.includes(product: :product_category).map do |row|
      product = row.product
      next if product.nil?

      on_hand   = row.stock.to_f
      cost      = row.cost_price.to_f
      sale      = row.sale_price.to_f
      daily     = demand[product.id].to_f / DEMAND_WINDOW_DAYS
      cover     = daily.positive? ? (on_hand / daily) : nil

      {
        id: product.id,
        name: product.title,
        code: product.code,
        category: product.product_category&.title || 'Uncategorised',
        on_hand: on_hand,
        in_stock: row.in_stock.to_f,
        out_stock: row.out_stock.to_f,
        cost_price: cost,
        sale_price: sale,
        # Capital tied up, and what it is worth if it all sells.
        cost_value: on_hand * cost,
        retail_value: on_hand * sale,
        margin: sale.positive? ? ((sale - cost) / sale * 100) : 0.0,
        daily_demand: daily,
        # nil cover means "nothing sold in the window" — genuinely different
        # from "lots of cover", and must not render as infinity.
        cover_days: cover,
        status: inventory_status(on_hand, cover)
      }
    end.compact.sort_by { |p| -p[:cost_value] }
  end

  # Units sold per product over the trailing demand window. Sales only —
  # a return or a purchase is not demand.
  def inventory_recent_demand
    window = DEMAND_WINDOW_DAYS.days.ago.beginning_of_day..Time.current

    SaleItem
      .joins(:sale)
      .where(sales: { kind: 'Sale', created_at: window })
      .group(:product_id)
      .sum(:quantity)
  end

  # Out > Low > Slow > OK. Order matters: a product with no stock is "out"
  # regardless of how slowly it was selling.
  def inventory_status(on_hand, cover)
    return :out  if on_hand <= 0
    return :low  if cover && cover < LOW_STOCK_DAYS
    # Stock that would take over a year to clear is capital sitting still.
    return :slow if cover && cover > 365
    return :idle if cover.nil?

    :ok
  end

  # Position figures — no period. What the shelf is worth today.
  def inventory_summary_position(products)
    cost_value   = products.sum { |p| p[:cost_value] }
    retail_value = products.sum { |p| p[:retail_value] }
    counts       = products.group_by { |p| p[:status] }.transform_values(&:size)

    {
      cost_value: cost_value,
      retail_value: retail_value,
      # Unrealised margin: what the shelf earns if it clears at list price.
      potential_margin: retail_value - cost_value,
      margin_pct: retail_value.positive? ? ((retail_value - cost_value) / retail_value * 100) : 0.0,
      skus: products.size,
      units: products.sum { |p| p[:on_hand] },
      out: counts[:out].to_i,
      low: counts[:low].to_i,
      slow: counts[:slow].to_i,
      idle: counts[:idle].to_i,
      ok: counts[:ok].to_i,
      # Capital at risk of never converting.
      slow_value: products.select { |p| %i[slow idle].include?(p[:status]) }
                          .sum { |p| p[:cost_value] }
    }
  end

  # Flow figures — governed by the period selector.
  def inventory_summary_flow(range, previous)
    inb  = inventory_movement(range, 'Purchase')
    outb = inventory_movement(range, 'Sale')
    inb_prev  = inventory_movement(previous, 'Purchase')
    outb_prev = inventory_movement(previous, 'Sale')

    {
      units_in: inb[:units],
      units_in_prev: inb_prev[:units],
      units_out: outb[:units],
      units_out_prev: outb_prev[:units],
      cost_in: inb[:value],
      cost_out: outb[:cost],
      # Net movement: positive means the shelf grew over the period.
      net_units: inb[:units] - outb[:units]
    }
  end

  def inventory_movement(range, type)
    voucher = VoucherQuery.model_for(type)
    scope = VoucherQuery.line_model_for(type)
            .joins(voucher.model_name.singular.to_sym)
            .where(voucher.table_name => { kind: type, created_at: range })

    {
      units: scope.sum(:quantity).to_f,
      value: scope.sum(:total_cost_price).to_f,
      cost: scope.sum(:total_cost_price).to_f
    }
  end

  # Daily in/out, for the movement chart. Zero-filled across the range.
  def inventory_summary_daily(range)
    ins  = daily_movement(range, 'Purchase')
    outs = daily_movement(range, 'Sale')

    (range.first.to_date..range.last.to_date).map do |date|
      { date: date, in_units: ins[date].to_f, out_units: outs[date].to_f }
    end
  end

  def daily_movement(range, type)
    voucher = VoucherQuery.model_for(type)
    VoucherQuery.line_model_for(type)
      .joins(voucher.model_name.singular.to_sym)
      .where(voucher.table_name => { kind: type, created_at: range })
      .group(Arel.sql("DATE(#{voucher.table_name}.created_at)"))
      .sum(:quantity)
  end

  # Stock value by category — where the capital is concentrated.
  def inventory_summary_categories(products)
    total = products.sum { |p| p[:cost_value] }

    products.group_by { |p| p[:category] }.map do |name, rows|
      value = rows.sum { |p| p[:cost_value] }
      {
        name: name,
        skus: rows.size,
        units: rows.sum { |p| p[:on_hand] },
        cost_value: value,
        retail_value: rows.sum { |p| p[:retail_value] },
        share: total.positive? ? (value / total * 100) : 0.0,
        at_risk: rows.count { |p| %i[out low].include?(p[:status]) }
      }
    end.sort_by { |c| -c[:cost_value] }
  end

  # What needs ordering, soonest first. The action list of the screen.
  def inventory_summary_reorder(products, limit: 10)
    products
      .select { |p| %i[out low].include?(p[:status]) }
      .sort_by { |p| [p[:status] == :out ? 0 : 1, p[:cover_days] || 0] }
      .first(limit)
  end

  # Capital that is not moving. The counterpart to the reorder list: one says
  # "buy this", the other says "stop buying this".
  def inventory_summary_dead(products, limit: 10)
    products
      .select { |p| %i[slow idle].include?(p[:status]) && p[:cost_value].positive? }
      .sort_by { |p| -p[:cost_value] }
      .first(limit)
  end

  # The Reports tab: the full product list, paginated.
  def inventory_summary_transactions(products, page: 1, per: 25)
    total = products.size
    pages = [(total.to_f / per).ceil, 1].max
    page  = page.to_i.clamp(1, pages)

    { records: products.slice((page - 1) * per, per) || [],
      total: total, page: page, per: per, pages: pages }
  end
end
