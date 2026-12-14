# frozen_string_literal: true

# Query layer for the Purchase Summary screen (purchase_summaries#index).
#
# Mirrors SalesSummaryAnalytics — same period handling, same two revenue bases,
# same "no figure is computed in a template" rule. The screen used to render
# hardcoded arrays; everything here is a query.
#
# The question this screen answers is not "how much did we sell" but "where is
# the money going, and to whom":
#
#   how much are we spending, and is that rising faster than sales?
#   which suppliers hold the spend?
#   what are we buying?
#   what is it costing us per unit, and is that moving?
module PurchaseSummaryAnalytics
  extend ActiveSupport::Concern

  # kind is an integer enum. Comparing the column against a string makes MySQL
  # coerce it to 0, so the scope is always built through the enum name.
  PURCHASE = 'Purchase'
  SALE = 'Sale'

  # Till / cash accounts. A purchase booked to one of these is counter trade,
  # not a named supplier.
  COUNTER_ACCOUNT_TITLES = ['Company Cash', 'Cash', 'Cash In Hand'].freeze

  private

  def purchase_summary_period
    today = Date.current

    case params[:period]
    when 'today'   then range = today.all_day
    when 'week'    then range = today.all_week
    when 'quarter' then range = today.all_quarter
    when 'year'    then range = today.all_year
    when 'custom'
      from = parse_purchase_date(params[:from]) || today.beginning_of_month
      to   = parse_purchase_date(params[:to])   || today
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

    [starts_at..ends_at, previous, purchase_period_label(starts_at..ends_at), partial]
  end

  def parse_purchase_date(value)
    return nil if value.blank?

    Date.parse(value)
  rescue ArgumentError, TypeError
    nil
  end

  def purchase_period_label(range)
    from = range.first.to_date
    to   = range.last.to_date

    return from.strftime('%-d %B %Y') if from == to
    return "#{from.strftime('%-d')}–#{to.strftime('%-d %B %Y')}" if from.month == to.month && from.year == to.year

    "#{from.strftime('%-d %b %Y')} – #{to.strftime('%-d %b %Y')}"
  end

  def purchase_scope(range)
    Purchase.where(kind: PURCHASE, created_at: range)
  end

  def purchase_item_scope(range)
    PurchaseItem
      .joins(:purchase)
      .where(purchases: { kind: Purchase.kinds[PURCHASE] })
      .where(purchases: { created_at: range })
  end

  # ── headline ──────────────────────────────────────────────────────────────

  def purchase_summary_headline(range, previous)
    current = purchase_scope(range)
    prior   = purchase_scope(previous)

    spend      = current.sum(:total_bill).to_f
    prev_spend = prior.sum(:total_bill).to_f
    invoices   = current.count
    prev_invoices = prior.count

    items = purchase_item_scope(range)
    units = items.sum(:quantity).to_f
    prev_units = purchase_item_scope(previous).sum(:quantity).to_f

    # The comparison that matters on a purchasing screen: spend against the
    # sales it funded. Buying more is only a problem if you are not selling it.
    revenue = Sale.where(kind: SALE, created_at: range).sum(:total_bill).to_f

    {
      spend: spend,
      spend_prev: prev_spend,
      invoices: invoices,
      invoices_prev: prev_invoices,
      units: units,
      units_prev: prev_units,
      average_invoice: invoices.positive? ? spend / invoices : 0.0,
      average_invoice_prev: prev_invoices.positive? ? prev_spend / prev_invoices : 0.0,
      suppliers: current
        .joins(:account)
        .where.not(accounts: { title: COUNTER_ACCOUNT_TITLES })
        .distinct.count(:account_id),
      revenue: revenue,
      # Purchase-to-sales ratio: what share of every rupee earned went back out
      # on stock. Over 100% means buying faster than selling.
      spend_ratio: revenue.positive? ? (spend / revenue) * 100 : 0.0,
      line_spend: items.sum(:total_cost_price).to_f
    }
  end

  # ── series ────────────────────────────────────────────────────────────────

  def purchase_summary_daily(range)
    rows = purchase_scope(range).group(Arel.sql('DATE(purchases.created_at)')).sum(:total_bill)
    by_date = rows.each_with_object({}) { |(k, v), h| h[k.to_date] = v.to_f }

    (range.first.to_date..range.last.to_date).map do |date|
      { date: date, value: by_date[date] || 0.0 }
    end
  end

  # ── suppliers ─────────────────────────────────────────────────────────────

  def purchase_summary_suppliers(range, limit: 10)
    rows = purchase_scope(range)
      .left_joins(:account)
      .group('accounts.id', 'accounts.title')
      .pluck(
        Arel.sql('accounts.id'),
        Arel.sql('accounts.title'),
        Arel.sql('COUNT(purchases.id)'),
        Arel.sql('SUM(purchases.total_bill)'),
        Arel.sql('MAX(purchases.created_at)')
      )
      .map { |id, title, invoices, spend, last|
        counter = title.blank? || COUNTER_ACCOUNT_TITLES.include?(title)
        { id: counter ? nil : id,
          name: counter ? 'Cash purchases' : title,
          invoices: invoices.to_i, spend: spend.to_f, last_order: last }
      }
      .group_by { |row| row[:name] }
      .map { |name, group|
        { id: group.first[:id], name: name,
          invoices: group.sum { |g| g[:invoices] },
          spend: group.sum { |g| g[:spend] },
          last_order: group.filter_map { |g| g[:last_order] }.max }
      }
      .sort_by { |row| -row[:spend] }

    total = rows.sum { |row| row[:spend] }

    rows.first(limit).map do |row|
      row.merge(
        share: total.positive? ? (row[:spend] / total) * 100 : 0.0,
        average_invoice: row[:invoices].positive? ? row[:spend] / row[:invoices] : 0.0
      )
    end
  end

  # ── what we buy ───────────────────────────────────────────────────────────

  def purchase_summary_categories(range)
    rows = purchase_item_scope(range)
      .joins(product: :product_category)
      .group('product_categories.id', 'product_categories.title')
      .pluck(
        Arel.sql('product_categories.id'),
        Arel.sql('product_categories.title'),
        Arel.sql('SUM(purchase_items.total_cost_price)'),
        Arel.sql('SUM(purchase_items.quantity)')
      )
      .map { |id, title, spend, units|
        { id: id, name: title, spend: spend.to_f, units: units.to_f }
      }
      .sort_by { |row| -row[:spend] }

    total = rows.sum { |row| row[:spend] }
    rows.map { |row| row.merge(share: total.positive? ? (row[:spend] / total) * 100 : 0.0) }
  end

  def purchase_summary_products(range, previous, limit: 10)
    prior = purchase_product_totals(previous).index_by { |row| row[:id] }
    rows  = purchase_product_totals(range)
    total = rows.sum { |row| row[:spend] }

    rows.first(limit).map do |row|
      was = prior[row[:id]]
      # Unit cost is the number a buyer actually negotiates on, and the one that
      # quietly moves against you between orders.
      unit_cost = row[:units].positive? ? row[:spend] / row[:units] : 0.0
      prev_unit = was && was[:units].positive? ? was[:spend] / was[:units] : 0.0

      row.merge(
        share: total.positive? ? (row[:spend] / total) * 100 : 0.0,
        unit_cost: unit_cost,
        unit_cost_prev: prev_unit,
        previous: was&.dig(:spend) || 0.0
      )
    end
  end

  def purchase_product_totals(range)
    purchase_item_scope(range)
      .joins(product: :product_category)
      .group('products.id', 'products.title', 'products.code', 'product_categories.title')
      .pluck(
        Arel.sql('products.id'),
        Arel.sql('products.title'),
        Arel.sql('products.code'),
        Arel.sql('product_categories.title'),
        Arel.sql('SUM(purchase_items.quantity)'),
        Arel.sql('SUM(purchase_items.total_cost_price)')
      )
      .map { |id, title, code, category, units, spend|
        { id: id, name: title, code: code, category: category,
          units: units.to_f, spend: spend.to_f }
      }
      .sort_by { |row| -row[:spend] }
  end

  # ── reports ───────────────────────────────────────────────────────────────

  def purchase_summary_transactions(range, page: 1, per: 25)
    scope = purchase_scope(range).left_joins(:account).order(created_at: :desc)
    total = scope.count
    rows  = scope.offset((page.to_i - 1) * per).limit(per).to_a

    detail = PurchaseItem
      .where(purchase_id: rows.map(&:id))
      .group(:purchase_id)
      .pluck(Arel.sql('purchase_id'), Arel.sql('COUNT(*)'), Arel.sql('SUM(quantity)'))
      .each_with_object({}) { |(id, lines, units), h| h[id] = { lines: lines.to_i, units: units.to_f } }

    names = PurchaseItem
      .where(purchase_id: rows.map(&:id))
      .joins(:product)
      .order(total_cost_price: :desc)
      .pluck(:purchase_id, Arel.sql('products.title'))
      .group_by(&:first)

    records = rows.map do |purchase|
      meta = detail[purchase.id] || { lines: 0, units: 0.0 }
      supplier = purchase.account&.title
      {
        id: purchase.id,
        date: purchase.created_at,
        bill_no: purchase.bill_no.presence || "PUR-#{purchase.id}",
        supplier: supplier.blank? || COUNTER_ACCOUNT_TITLES.include?(supplier) ? 'Cash purchase' : supplier,
        products: (names[purchase.id] || []).map(&:last).first(3).join(', '),
        lines: meta[:lines],
        units: meta[:units],
        discount: purchase.discount_price.to_f,
        total: purchase.total_bill.to_f
      }
    end

    { records: records, total: total, page: page.to_i, per: per,
      pages: (total / per.to_f).ceil }
  end

  def purchase_summary_activity(range)
    rows = purchase_scope(range)
      .group(
        Arel.sql('WEEKDAY(purchases.created_at)'),
        Arel.sql('HOUR(purchases.created_at)')
      )
      .sum(:total_bill)

    grid = Hash.new(0.0)
    hours = []

    rows.each do |(weekday, hour), value|
      grid[[weekday.to_i, hour.to_i]] = value.to_f
      hours << hour.to_i
    end

    span = hours.uniq.sort
    span = (9..20).to_a if span.empty?

    { hours: span, grid: grid, peak: grid.max_by { |_, v| v } || [[nil, nil], 0.0] }
  end
end
