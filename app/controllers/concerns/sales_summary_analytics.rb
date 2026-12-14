# frozen_string_literal: true

# Query layer for the Sales Summary screen (sales#index).
#
# The screen used to render hardcoded arrays ('Electronics', 'Clothing', …) in
# each partial's ApexCharts config. Everything it draws now comes from here.
#
# Two revenue bases exist in this schema and they are NOT interchangeable:
#
#   * invoice value — sales.total_bill. Every Sale invoice has
#     one, so period totals, invoice counts and customer analysis use it.
#   * line-item value — sale_items.total_sale_price. Only invoices
#     entered through the item grid have rows, so product, category and margin
#     analysis use it and will read lower than the invoice total.
#
# Panels label which base they are on rather than silently mixing them.
module SalesSummaryAnalytics
  extend ActiveSupport::Concern

  # kind is an integer enum. Comparing the column against a string makes MySQL
  # coerce it to 0, so the scope is always built through the enum name.
  SALE = 'Sale'

  # Till / cash accounts. An invoice booked to one of these is counter trade,
  # not a named buyer, so customer analysis folds them into "Walk-in counter"
  # rather than ranking the till as the shop's best customer.
  COUNTER_ACCOUNT_TITLES = ['Company Cash', 'Cash', 'Cash In Hand'].freeze

  private

  # Resolves the requested window, defaulting to the current month, and returns
  # [range, previous_range, label, partial].
  #
  # A period still in progress is truncated at today. Without that, the first
  # of the month compares one day of trade against a full previous month and
  # every delta reads as a catastrophic collapse — an artifact of the calendar,
  # not a business signal. Truncating means "month to date vs the same days of
  # last month", which is the comparison a shopkeeper actually wants.
  def sales_summary_period
    today = Date.current

    case params[:period]
    when 'today'    then range = today.all_day
    when 'week'     then range = today.all_week
    when 'quarter'  then range = today.all_quarter
    when 'year'     then range = today.all_year
    when 'custom'
      from = parse_summary_date(params[:from]) || today.beginning_of_month
      to   = parse_summary_date(params[:to])   || today
      range = from.beginning_of_day..to.end_of_day
    else
      range = today.all_month
    end

    # Date-based ranges (all_month, all_week…) and Time-based ones both reach
    # here; normalise to Time so the arithmetic below is uniform.
    starts_at = range.first.to_time
    ends_at   = range.last.to_time

    # True when the window runs past today, i.e. the period is not over yet.
    partial = range.last.to_date > today
    ends_at = today.end_of_day.to_time if partial

    span = ends_at - starts_at
    previous = (starts_at - span - 1.second)..(starts_at - 1.second)

    [starts_at..ends_at, previous, sales_summary_period_label(starts_at..ends_at), partial]
  end

  def parse_summary_date(value)
    return nil if value.blank?

    Date.parse(value)
  rescue ArgumentError, TypeError
    nil
  end

  def sales_summary_period_label(range)
    from = range.first.to_date
    to   = range.last.to_date

    return from.strftime('%-d %B %Y') if from == to
    return "#{from.strftime('%-d')}–#{to.strftime('%-d %B %Y')}" if from.month == to.month && from.year == to.year

    "#{from.strftime('%-d %b %Y')} – #{to.strftime('%-d %b %Y')}"
  end

  def sale_scope(range)
    Sale.where(kind: SALE, created_at: range)
  end

  def sale_item_scope(range)
    SaleItem
      .joins(:sale)
      .where(sales: { kind: Sale.kinds[SALE] })
      .where(sales: { created_at: range })
  end

  # ── headline ──────────────────────────────────────────────────────────────

  # The executive strip. Every figure carries its own previous-period value so
  # the view never has to compute a delta itself.
  def sales_summary_headline(range, previous)
    current = sale_scope(range)
    prior   = sale_scope(previous)

    revenue      = current.sum(:total_bill).to_f
    prev_revenue = prior.sum(:total_bill).to_f
    invoices     = current.count
    prev_invoices = prior.count

    items  = sale_item_scope(range)
    units  = items.sum(:quantity).to_f
    line_revenue = items.sum(:total_sale_price).to_f
    line_cost    = items.sum(:total_cost_price).to_f

    prev_units = sale_item_scope(previous).sum(:quantity).to_f

    {
      revenue: revenue,
      revenue_prev: prev_revenue,
      invoices: invoices,
      invoices_prev: prev_invoices,
      units: units,
      units_prev: prev_units,
      average_invoice: invoices.positive? ? revenue / invoices : 0.0,
      average_invoice_prev: prev_invoices.positive? ? prev_revenue / prev_invoices : 0.0,
      customers: current
        .joins(:account)
        .where.not(accounts: { title: COUNTER_ACCOUNT_TITLES })
        .distinct.count(:account_id),
      line_revenue: line_revenue,
      cost: line_cost,
      profit: line_revenue - line_cost,
      margin: line_revenue.positive? ? ((line_revenue - line_cost) / line_revenue) * 100 : 0.0
    }
  end

  # ── time series ───────────────────────────────────────────────────────────

  # Daily revenue across the window, zero-filled so a day with no trade draws a
  # point at zero rather than pulling the line to the next date that has one.
  def sales_summary_daily(range)
    rows = sale_scope(range).group(Arel.sql('DATE(sales.created_at)')).sum(:total_bill)
    by_date = rows.each_with_object({}) { |(k, v), h| h[k.to_date] = v.to_f }

    (range.first.to_date..range.last.to_date).map do |date|
      { date: date, value: by_date[date] || 0.0 }
    end
  end

  # ── breakdowns ────────────────────────────────────────────────────────────

  def sales_summary_categories(range, previous)
    current = category_totals(range)
    prior   = category_totals(previous)
    total   = current.sum { |row| row[:revenue] }

    current.map do |row|
      was = prior.find { |p| p[:id] == row[:id] }&.dig(:revenue) || 0.0
      row.merge(
        share: total.positive? ? (row[:revenue] / total) * 100 : 0.0,
        previous: was,
        growth: growth_between(was, row[:revenue])
      )
    end
  end

  def category_totals(range)
    sale_item_scope(range)
      .joins(product: :product_category)
      .group('product_categories.id', 'product_categories.title')
      .pluck(
        Arel.sql('product_categories.id'),
        Arel.sql('product_categories.title'),
        Arel.sql('SUM(sale_items.total_sale_price)'),
        Arel.sql('SUM(sale_items.quantity)'),
        Arel.sql('SUM(sale_items.total_sale_price - sale_items.total_cost_price)')
      )
      .map { |id, title, revenue, units, profit|
        { id: id, name: title, revenue: revenue.to_f, units: units.to_f, profit: profit.to_f }
      }
      .sort_by { |row| -row[:revenue] }
  end

  def sales_summary_products(range, previous, limit: 10)
    prior = product_totals(previous).index_by { |row| row[:id] }
    rows  = product_totals(range)
    total = rows.sum { |row| row[:revenue] }

    rows.first(limit).map do |row|
      was = prior[row[:id]]&.dig(:revenue) || 0.0
      row.merge(
        share: total.positive? ? (row[:revenue] / total) * 100 : 0.0,
        previous: was,
        growth: growth_between(was, row[:revenue]),
        margin: row[:revenue].positive? ? (row[:profit] / row[:revenue]) * 100 : 0.0
      )
    end
  end

  def product_totals(range)
    sale_item_scope(range)
      .joins(product: :product_category)
      .group('products.id', 'products.title', 'products.code', 'product_categories.title')
      .pluck(
        Arel.sql('products.id'),
        Arel.sql('products.title'),
        Arel.sql('products.code'),
        Arel.sql('product_categories.title'),
        Arel.sql('SUM(sale_items.quantity)'),
        Arel.sql('SUM(sale_items.total_sale_price)'),
        Arel.sql('SUM(sale_items.total_sale_price - sale_items.total_cost_price)')
      )
      .map { |id, title, code, category, units, revenue, profit|
        { id: id, name: title, code: code, category: category,
          units: units.to_f, revenue: revenue.to_f, profit: profit.to_f }
      }
      .sort_by { |row| -row[:revenue] }
  end

  # Invoices booked to no account — or to a till/cash account rather than a
  # party — are counter trade, not a customer. They are merged into one
  # "Walk-in counter" row: it is usually a material share of a shop's revenue,
  # so hiding it would distort every share below, but listing the till as if it
  # were a buyer is worse.
  def sales_summary_customers(range, limit: 10)
    rows = sale_scope(range)
      .left_joins(:account)
      .group('accounts.id', 'accounts.title')
      .pluck(
        Arel.sql('accounts.id'),
        Arel.sql('accounts.title'),
        Arel.sql('COUNT(sales.id)'),
        Arel.sql('SUM(sales.total_bill)'),
        Arel.sql('MAX(sales.created_at)')
      )
      .map { |id, title, invoices, revenue, last_order|
        counter = counter_trade?(title)
        { id: counter ? nil : id,
          name: counter ? 'Walk-in counter' : title,
          invoices: invoices.to_i, revenue: revenue.to_f, last_order: last_order }
      }
      .group_by { |row| row[:name] }
      .map { |name, group|
        { id: group.first[:id], name: name,
          invoices: group.sum { |g| g[:invoices] },
          revenue: group.sum { |g| g[:revenue] },
          last_order: group.filter_map { |g| g[:last_order] }.max }
      }
      .sort_by { |row| -row[:revenue] }

    total = rows.sum { |row| row[:revenue] }

    rows.first(limit).map do |row|
      row.merge(
        share: total.positive? ? (row[:revenue] / total) * 100 : 0.0,
        average_invoice: row[:invoices].positive? ? row[:revenue] / row[:invoices] : 0.0
      )
    end
  end

  # ── trading pattern ───────────────────────────────────────────────────────

  # Revenue by weekday × hour. MySQL's WEEKDAY() is 0 = Monday, which is the
  # order the grid renders in, so no remapping is needed.
  def sales_summary_activity(range)
    rows = sale_scope(range)
      .group(
        Arel.sql('WEEKDAY(sales.created_at)'),
        Arel.sql('HOUR(sales.created_at)')
      )
      .sum(:total_bill)

    grid = Hash.new(0.0)
    hours = []

    rows.each do |(weekday, hour), value|
      grid[[weekday.to_i, hour.to_i]] = value.to_f
      hours << hour.to_i
    end

    # Only render hours the shop actually trades in — a fixed 00–23 axis would
    # be mostly empty columns for a business that opens at nine.
    span = hours.uniq.sort
    span = (9..20).to_a if span.empty?

    { hours: span, grid: grid,
      peak: grid.max_by { |_, v| v } || [[nil, nil], 0.0] }
  end

  def sales_summary_weekdays(range)
    rows = sale_scope(range)
      .group(Arel.sql('WEEKDAY(sales.created_at)'))
      .sum(:total_bill)

    names = %w[Monday Tuesday Wednesday Thursday Friday Saturday Sunday]
    total = rows.values.sum(&:to_f)

    rows.map { |weekday, value|
      { index: weekday.to_i, name: names[weekday.to_i], revenue: value.to_f,
        share: total.positive? ? (value.to_f / total) * 100 : 0.0 }
    }.sort_by { |row| -row[:revenue] }
  end

  # ── reports ───────────────────────────────────────────────────────────────

  # The transaction grain. Item count and unit count come from a grouped
  # subquery rather than a per-row COUNT, so the table stays one query deep.
  def sales_summary_transactions(range, page: 1, per: 25)
    scope = sale_scope(range).left_joins(:account).order(created_at: :desc)
    total = scope.count
    rows  = scope.offset((page.to_i - 1) * per).limit(per).to_a

    detail = SaleItem
      .where(sale_id: rows.map(&:id))
      .group(:sale_id)
      .pluck(
        Arel.sql('sale_id'),
        Arel.sql('COUNT(*)'),
        Arel.sql('SUM(quantity)')
      )
      .each_with_object({}) { |(id, lines, units), h| h[id] = { lines: lines.to_i, units: units.to_f } }

    names = SaleItem
      .where(sale_id: rows.map(&:id))
      .joins(:product)
      .order(total_sale_price: :desc)
      .pluck(:sale_id, Arel.sql('products.title'))
      .group_by(&:first)

    records = rows.map do |sale|
      meta = detail[sale.id] || { lines: 0, units: 0.0 }
      {
        id: sale.id,
        date: sale.created_at,
        bill_no: sale.bill_no.presence || "INV-#{sale.id}",
        customer: counter_trade?(sale.account&.title) ? 'Walk-in counter' : sale.account.title,
        products: (names[sale.id] || []).map(&:last).first(3).join(', '),
        lines: meta[:lines],
        units: meta[:units],
        discount: sale.discount_price.to_f,
        total: sale.total_bill.to_f
      }
    end

    { records: records, total: total, page: page.to_i, per: per,
      pages: (total / per.to_f).ceil }
  end

  def sales_summary_by_day(range)
    sales_summary_daily(range)
  end

  def counter_trade?(account_title)
    account_title.blank? || COUNTER_ACCOUNT_TITLES.include?(account_title)
  end

  def growth_between(previous, current)
    return nil if previous.to_f.zero?

    ((current.to_f - previous.to_f) / previous.to_f) * 100
  end
end
