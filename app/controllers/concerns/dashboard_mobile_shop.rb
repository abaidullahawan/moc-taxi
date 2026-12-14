# frozen_string_literal: true

# Dashboard payload for MobileShop tenants: shops that sell serial-tracked
# goods. Each unit carries its own serial (IMEI, camera or DVR serial), bought
# and sold at its own price.
#
# The sys_type is named for phones. The live tenant (EWS) sells CCTV and
# networking gear, though: 942 products, 576 tracked by serial, brands in
# item_types (Hikvision, Dahua, TP-Link...), 127k serial_numbers rows. It
# invoices like any POS tenant, so the money cards and the shared analytics
# still hold. Those cards can't show what this kind of shop runs on:
#
#   Sales     the period's takings and gross profit, split by brand and model
#   Shelf     the serials in stock, what they cost, and how long they've sat.
#             A model that has sat for six months is cash tied up in something
#             that is going out of date.
#   Serials   units bought, sold and returned in the period; products whose
#             serials no longer match their stock (the stock-take page fixes
#             those); models that are selling but have run out.
#
# Sales figures come from the same lines as V2::Analytics::FinancialOverviewPayload
# (sale_items on kind 'Sale', by sales.created_at), so the two agree. They are
# limited to the user's branches (BranchReadScope).
#
# Serial figures come from serial_numbers, which has no branch, so they cover
# the whole company. They use the stock rule SerialNumber.in_stock_counts and the
# warranty pages use: a serial is in stock while more of its rows came in than
# went out.
module DashboardMobileShop
  extend ActiveSupport::Concern

  SHOP_PERIODS = {
    'today' => 'Today',
    '7d'    => '7 days',
    '30d'   => '30 days',
    '90d'   => '90 days',
    'ytd'   => 'This year'
  }.freeze

  SHOP_DEFAULT_PERIOD = '30d'

  # Buckets for how long a serial has been in stock, counted from the last
  # purchase that brought it in.
  SHOP_AGE_BUCKETS = [
    [0, 30, 'Under a month'],
    [31, 90, '1–3 months'],
    [91, 180, '3–6 months'],
    [181, 365, '6–12 months'],
    [366, nil, 'Over a year']
  ].freeze

  # The day after which a serial counts as slow stock in the "Sitting longest" list.
  SHOP_SLOW_DAYS = 180

  # Products sold within this many days, now at zero stock, show in
  # "Selling, but out of stock".
  SHOP_SELLING_DAYS = 30

  # Rows each list shows. The dashboard is a quick look; the full lists are
  # one click away.
  SHOP_LIST = 6

  def dashboard_mobile_shop?
    DashboardHelper::DASHBOARD_SCOPE_BY_SYS_TYPE[pos_setting_sys_type] == 'mobile_shop'
  end

  # Two caches, five minutes each, like the kiln and cold-store dashboards:
  #
  #   period    sales, brands, models, serials moved. Keyed by period.
  #   standing  the shelf, the mismatches, the sold-out list, warranty. These
  #             don't depend on the period, and they're the slow half (they
  #             read every serial_numbers row, about 1.5s on EWS). With their
  #             own key, switching the period doesn't recompute them.
  #
  # Both keys include:
  #   - the tenant
  #   - the day, so 'today' and the stock ages are rebuilt after midnight
  #   - the branches being read. Sales are limited to the user's branches, so
  #     without them a one-branch user would get the whole company's figures
  #     cached by someone with access to every branch.
  #   - the history floor being read (HistoryAccess), for the same reason.
  def mobile_shop_dashboard_payload(period)
    period = SHOP_PERIODS.key?(period.to_s) ? period.to_s : SHOP_DEFAULT_PERIOD
    return nil unless SerialNumber.table_exists?

    key = ['dashboard/mobile_shop/v1', RequestStore.store[:company_type], Date.current.iso8601,
           Array(Current.read_branch_ids).sort.join(','), Current.read_history_floor&.to_date&.iso8601]

    figures = Rails.cache.fetch(key + ['period', period], expires_in: 5.minutes) do
      range, prev_range = shop_period_ranges(period)
      {
        period:  period,
        label:   SHOP_PERIODS[period],
        days:    ((range.end.to_date - range.begin.to_date).to_i + 1),
        grain:   shop_grain(period),
        sales:   shop_sales_payload(range, prev_range, period),
        brands:  shop_brands_payload(range),
        models:  shop_models_payload(range),
        serials: shop_serials_payload(range, prev_range)
      }
    end

    standing = Rails.cache.fetch(key + ['standing'], expires_in: 5.minutes) do
      {
        shelf:    shop_shelf_payload(shop_shelf_rows),
        mismatch: shop_mismatch_payload,
        sold_out: shop_sold_out_payload,
        warranty: shop_warranty_payload
      }
    end

    figures.merge(standing)
  end

  private

  # [current, previous]. The previous range has the same length and ends where
  # the current one starts. Both stop at now, never at the end of the month or
  # year, so a period is never compared with days that haven't happened yet.
  def shop_period_ranges(period)
    now = Time.current
    start = case period
            when 'today' then now.beginning_of_day
            when '7d'    then 6.days.ago.beginning_of_day
            when '90d'   then 89.days.ago.beginning_of_day
            when 'ytd'   then now.beginning_of_year
            else 29.days.ago.beginning_of_day
            end
    length = now - start
    prev_start = period == 'ytd' ? start - 1.year : start - length
    # Serial counts (serial_numbers, unscoped) start at the user's history
    # floor as the scoped sales do (HistoryAccess).
    [history_range(start..now), history_range(prev_start..(prev_start + length))]
  end

  # How the trend chart groups the period. The server picks it, so each
  # period is charted at a scale it can show.
  def shop_grain(period)
    case period
    when 'today' then 'hour'
    when 'ytd'   then 'month'
    else 'day'
    end
  end

  # The FinancialOverviewPayload lines: sale_items on invoices of kind Sale,
  # by the invoice's date.
  def shop_sale_lines(range)
    SaleItem.joins(:sale).where(sales: { kind: 'Sale', created_at: range })
  end

  # --- sales -------------------------------------------------------------------

  def shop_sales_payload(range, prev_range, period)
    {
      now:   shop_sales_totals(range),
      prev:  shop_sales_totals(prev_range),
      trend: shop_sales_trend(range, period)
    }
  end

  def shop_sales_totals(range)
    revenue, cost, units = shop_sale_lines(range)
                           .pick(Arel.sql('COALESCE(SUM(sale_items.total_sale_price), 0)'),
                                 Arel.sql('COALESCE(SUM(sale_items.total_cost_price), 0)'),
                                 Arel.sql('COALESCE(SUM(sale_items.quantity), 0)'))
    revenue = revenue.to_f
    profit = revenue - cost.to_f
    bills = Sale.where(kind: 'Sale', created_at: range).count

    {
      revenue: revenue,
      profit:  profit,
      margin:  revenue.positive? ? (profit / revenue * 100).round(1) : nil,
      units:   units.to_f,
      bills:   bills,
      average: bills.positive? ? revenue / bills : 0.0,
      serials: SerialNumber.where(side: 'sale', serial_type: SerialNumber::SOLD_KINDS, voucher_date: range).count
    }
  end

  # One row per hour, day or month in the period, including empty ones, so
  # the chart's x-axis is evenly spaced.
  def shop_sales_trend(range, period)
    fmt, step, label = case shop_grain(period)
                       when 'hour'  then ['%Y-%m-%d %H', 1.hour, ->(t) { t.strftime('%-l %p') }]
                       when 'month' then ['%Y-%m', 1.month, ->(t) { t.strftime('%b') }]
                       else ['%Y-%m-%d', 1.day, ->(t) { t.strftime('%-d %b') }]
                       end
    group = Arel.sql("DATE_FORMAT(sales.created_at, '#{fmt}')")
    rows = shop_sale_lines(range).group(group)
                                 .pluck(group, Arel.sql('SUM(sale_items.total_sale_price)'),
                                        Arel.sql('SUM(sale_items.total_cost_price)'))
                                 .to_h { |key, rev, cost| [key, [rev.to_f, cost.to_f]] }

    # MySQL's DATE_FORMAT and Ruby's strftime read these three formats alike,
    # so the keys made here match the SQL's.
    t = shop_grain(period) == 'month' ? range.begin.beginning_of_month : range.begin
    out = []
    while t <= range.end
      rev, cost = rows.fetch(t.strftime(fmt), [0.0, 0.0])
      out << { label: label.call(t), revenue: rev.round, profit: (rev - cost).round }
      t += step
    end
    # Drop empty hours at either end of 'today' so the chart covers the
    # hours the shop was open, not the whole day.
    if shop_grain(period) == 'hour'
      out = out.drop_while { |r| r[:revenue].zero? }.reverse.drop_while { |r| r[:revenue].zero? }.reverse
    end
    out
  end

  # Sales by brand (item_types). A raw join, so lines of a deleted product or
  # brand are still counted under it; otherwise brand totals wouldn't add up
  # to the period's total.
  def shop_brands_payload(range)
    rows = shop_sale_lines(range)
           .joins('LEFT JOIN products bp ON bp.id = sale_items.product_id')
           .joins('LEFT JOIN item_types bt ON bt.id = bp.item_type_id')
           .group('bt.id', 'bt.title')
           .pluck('bt.id', 'bt.title',
                  Arel.sql('SUM(sale_items.total_sale_price)'),
                  Arel.sql('SUM(sale_items.total_cost_price)'),
                  Arel.sql('SUM(sale_items.quantity)'))
           .map do |id, title, rev, cost, units|
             { id: id, title: title.presence || 'No brand', revenue: rev.to_f, profit: rev.to_f - cost.to_f,
               units: units.to_f }
           end
           .sort_by { |r| -r[:revenue] }

    total = rows.sum { |r| r[:revenue] }
    shown = rows.first(SHOP_LIST)
    rest = rows.drop(SHOP_LIST)
    {
      rows:  shown,
      other: rest.any? ? { count: rest.size, revenue: rest.sum { |r| r[:revenue] } } : nil,
      total: total
    }
  end

  # The models bringing in the most. Margin is shown beside each, because a
  # model can sell well and still make little.
  def shop_models_payload(range)
    shop_sale_lines(range)
      .joins('LEFT JOIN products mp ON mp.id = sale_items.product_id')
      .joins('LEFT JOIN item_types mt ON mt.id = mp.item_type_id')
      .group('sale_items.product_id', 'mp.title', 'mt.title')
      .order(Arel.sql('SUM(sale_items.total_sale_price) DESC'))
      .limit(SHOP_LIST)
      .pluck('sale_items.product_id', 'mp.title', 'mt.title',
             Arel.sql('SUM(sale_items.total_sale_price)'),
             Arel.sql('SUM(sale_items.total_cost_price)'),
             Arel.sql('SUM(sale_items.quantity)'))
      .map do |id, title, brand, rev, cost, units|
        rev = rev.to_f
        { id: id, title: title.presence || "Product ##{id}", brand: brand, revenue: rev, units: units.to_f,
          margin: rev.positive? ? ((rev - cost.to_f) / rev * 100).round(1) : nil }
      end
  end

  # --- serials -----------------------------------------------------------------

  # Serials moved in the period, grouped the way the warranty pages' cards
  # group them (SerialNumber::CARDS).
  def shop_serials_payload(range, prev_range)
    count = lambda do |r|
      SerialNumber.where(voucher_date: r).group(:side, :serial_type).count
    end
    now = count.call(range)
    prev = count.call(prev_range)
    pick = lambda do |counts, side, kinds|
      counts.sum { |(s, k), n| s == side && kinds.include?(k) ? n : 0 }
    end

    figures = {
      bought:   ['purchase', SerialNumber::BOUGHT_KINDS],
      sold:     ['sale', SerialNumber::SOLD_KINDS],
      returned: ['sale', SerialNumber::SALE_RETURN_KINDS],
      sent_back: ['purchase', SerialNumber::PURCHASE_RETURN_KINDS],
      damaged:  [nil, SerialNumber::SETTLEMENT_KINDS]
    }

    figures.to_h do |key, (side, kinds)|
      cur = side ? pick.call(now, side, kinds) : now.sum { |(_, k), n| kinds.include?(k) ? n : 0 }
      was = side ? pick.call(prev, side, kinds) : prev.sum { |(_, k), n| kinds.include?(k) ? n : 0 }
      [key, { now: cur, prev: was }]
    end
  end

  # One row per (product, age bucket) for the serials in stock: units, their
  # value at the price each was last bought for, and the oldest date in.
  #
  # Per serial, the same sum SerialNumber.in_stock_counts takes:
  # min(max(net, 0), bought) units in stock, where net = ins less outs. Its
  # age and cost come from the last purchase that brought it in. The bucket is
  # worked out in SQL, so Ruby gets one row per product and bucket instead of
  # one per serial.
  def shop_shelf_rows
    q = ->(list) { SerialNumber.quoted_list(list) }
    out = "(serial_type IN (#{q.call(SerialNumber::OUT_KINDS)}) OR " \
          "(side = 'purchase' AND serial_type IN (#{q.call(SerialNumber::SETTLEMENT_KINDS)})))"
    stocked = "serial_type IN (#{q.call(SerialNumber::STOCKED_KINDS)})"

    per_serial = <<~SQL.squish
      SELECT product_id,
             LEAST(GREATEST(SUM(CASE WHEN serial_type IN (#{q.call(SerialNumber::IN_KINDS)}) THEN 1
                                     WHEN #{out} THEN -1 ELSE 0 END), 0),
                   SUM(CASE WHEN #{stocked} THEN 1 ELSE 0 END)) AS units,
             MAX(CASE WHEN #{stocked} THEN voucher_date END) AS last_in,
             CAST(SUBSTRING_INDEX(GROUP_CONCAT(CASE WHEN #{stocked} THEN price END
                                               ORDER BY voucher_date DESC, id DESC), ',', 1)
                  AS DECIMAL(15,2)) AS cost
      FROM serial_numbers
      GROUP BY product_id, title
    SQL

    today = SerialNumber.connection.quote(Date.current)
    age = "DATEDIFF(#{today}, x.last_in)"
    bucket = SHOP_AGE_BUCKETS.each_with_index.map do |(_, max, _), i|
      max ? "WHEN #{age} <= #{max} THEN #{i}" : "ELSE #{i}"
    end.join(' ')

    SerialNumber.connection.select_rows(<<~SQL.squish).map do |pid, b, units, value, oldest|
      SELECT x.product_id, CASE #{bucket} END AS bucket,
             SUM(x.units), SUM(x.units * COALESCE(x.cost, 0)), MIN(x.last_in)
      FROM (#{per_serial}) x
      WHERE x.units > 0
      GROUP BY x.product_id, bucket
    SQL
      { product_id: pid.to_i, bucket: b.to_i, units: units.to_i, value: value.to_f,
        oldest: oldest && Time.zone.parse(oldest.to_s) }
    end
  end

  def shop_shelf_payload(rows)
    buckets = SHOP_AGE_BUCKETS.each_with_index.map do |(min, _max, label), i|
      mine = rows.select { |r| r[:bucket] == i }
      { label: label, min: min, units: mine.sum { |r| r[:units] }, value: mine.sum { |r| r[:value] },
        products: mine.map { |r| r[:product_id] }.uniq.size }
    end

    # Models with serials older than SHOP_SLOW_DAYS, most money tied up first.
    slow_from = SHOP_AGE_BUCKETS.index { |min, _, _| min > SHOP_SLOW_DAYS }
    slow = rows.select { |r| r[:bucket] >= slow_from }
               .group_by { |r| r[:product_id] }
               .map do |pid, list|
                 { product_id: pid, units: list.sum { |r| r[:units] }, value: list.sum { |r| r[:value] },
                   oldest: list.filter_map { |r| r[:oldest] }.min }
               end
               .sort_by { |r| -r[:value] }
    names = Product.unscoped.where(id: slow.first(SHOP_LIST).map { |r| r[:product_id] })
                   .left_joins(:item_type).pluck(:id, :title, 'item_types.title').to_h { |id, t, b| [id, [t, b]] }

    # Untracked stock (cables, connectors, boxes) at product cost, so the
    # shelf's value covers everything on it, not only the serials.
    other_units, other_value = Product.where(with_serial: [false, nil]).where('stock > 0')
                                      .pick(Arel.sql('COALESCE(SUM(stock), 0)'),
                                            Arel.sql('COALESCE(SUM(stock * COALESCE(cost, 0)), 0)'))

    {
      units:    buckets.sum { |b| b[:units] },
      value:    buckets.sum { |b| b[:value] },
      products: rows.map { |r| r[:product_id] }.uniq.size,
      buckets:  buckets,
      slow:     slow.first(SHOP_LIST).map do |r|
        title, brand = names[r[:product_id]]
        r.merge(title: title || "Product ##{r[:product_id]}", brand: brand)
      end,
      slow_count: slow.size,
      slow_value: slow.sum { |r| r[:value] },
      other:    { units: other_units.to_f, value: other_value.to_f }
    }
  end

  # Products whose serials in stock differ from their stock count. Uses the
  # same list as the stock-take page (SerialStockTake.mismatched), so the
  # dashboard and that page always agree.
  def shop_mismatch_payload
    return nil unless SerialAdjustment.table_exists?

    # Stock against serials is worked out from every document (HistoryAccess).
    rows = HistoryAccess.everything { SerialStockTake.mismatched }
    {
      count: rows.size,
      more:  rows.count { |r| r[:in_stock] > r[:stock] },
      fewer: rows.count { |r| r[:in_stock] < r[:stock] },
      rows:  rows.first(SHOP_LIST).map do |r|
        { product_id: r[:product].id, title: r[:product].title, stock: r[:stock], in_stock: r[:in_stock] }
      end
    }
  end

  # Products sold in the last SHOP_SELLING_DAYS that are now at zero stock or
  # below, ordered by units sold in that time: the reorder list.
  def shop_sold_out_payload
    window = SHOP_SELLING_DAYS.days.ago.beginning_of_day..Time.current
    sold = shop_sale_lines(window)
           .joins('INNER JOIN products op ON op.id = sale_items.product_id')
           .where('op.stock <= 0 AND op.deleted_at IS NULL')
           .group('sale_items.product_id', 'op.title', 'op.stock')
           .order(Arel.sql('SUM(sale_items.quantity) DESC'))
           .pluck('sale_items.product_id', 'op.title', 'op.stock', Arel.sql('SUM(sale_items.quantity)'),
                  Arel.sql('MAX(sales.created_at)'))
    {
      count: sold.size,
      rows:  sold.first(SHOP_LIST).map do |id, title, stock, units, last|
        { product_id: id, title: title, stock: stock.to_f, units: units.to_f, last_sold: last }
      end
    }
  end

  # Sold serials still under the product's warranty_months, and how many run
  # out within 30 days. Nil if no product has a warranty period (EWS has none),
  # so the panel isn't shown as a row of zeros.
  def shop_warranty_payload
    return nil unless Product.column_names.include?('warranty_months')
    return nil unless Product.where('warranty_months > 0').exists?

    sold = SerialNumber.where(side: 'sale', serial_type: SerialNumber::SOLD_KINDS)
    now = Time.current
    {
      covered:  sold.under_warranty(now).count,
      expiring: sold.under_warranty(now).warranty_expired(now + 30.days).count
    }
  end
end
