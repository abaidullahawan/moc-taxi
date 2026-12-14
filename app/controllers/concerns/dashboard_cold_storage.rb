# frozen_string_literal: true

# Dashboard payload for cold-storage tenants.
#
# A cold store earns rent on space, not margin on goods. Parties' goods move
# through four documents, each on its own screen:
#
#   Gate entry  (OrderInward)          arrives at the gate — "Inward without Racking"
#   Racking     (ColdStorageInward)    placed in a room/rack, rent clock starts
#   Gate pass   (OrderOutward)         cleared to leave — "Outward without Racking"
#   Issue       (ColdStorageOutward)   released from the rack, rent billed per line
#
# The POS dashboard reads invoices, which a cold store never raises, so it
# showed a page of zeros. What the owner watches instead: how full each room
# is, how long goods have sat (old lots are rent at risk), what came in and
# went out, and the rent earned and building up.
#
# "Held" is ColdStorageInwardItem#balance_qty, kept by ColdStorageBalance —
# the same column the Inward-with-Racking screen's "Still Held" tile reads, so
# the two agree.
module DashboardColdStorage
  extend ActiveSupport::Concern

  STORE_PERIODS = {
    'today' => 'Today',
    '7d'    => '7 days',
    '30d'   => '30 days',
    'mtd'   => 'This month'
  }.freeze

  STORE_DEFAULT_PERIOD = '30d'

  # Days-in-store buckets for the ageing panel. The last one is where lots
  # usually outlive the season they were stored for.
  STORE_AGE_BUCKETS = [
    [0, 30, '0–30 days'],
    [31, 90, '1–3 months'],
    [91, 180, '3–6 months'],
    [181, nil, 'Over 6 months']
  ].freeze

  def dashboard_cold_storage?
    DashboardHelper::DASHBOARD_SCOPE_BY_SYS_TYPE[pos_setting_sys_type] == 'cold_storage'
  end

  # Cached for five minutes per tenant, period and day, like the kiln
  # dashboard: documents are entered through the day in batches, and the day
  # in the key keeps a 'today' window from outliving midnight.
  def cold_storage_dashboard_payload(period)
    period = STORE_PERIODS.key?(period.to_s) ? period.to_s : STORE_DEFAULT_PERIOD

    Rails.cache.fetch(
      ['dashboard/cold_storage/v3', RequestStore.store[:company_type], period, Date.current.iso8601],
      expires_in: 5.minutes
    ) do
      range, prev_range = store_period_ranges(period)
      held = store_held_lots

      {
        period:  period,
        range:   range,
        flow:    store_flow_payload(range, prev_range),
        held:    store_held_payload(held),
        ageing:  store_ageing_payload(held),
        rent:    store_rent_payload(held, range, prev_range),
        parties: store_parties_payload(held),
        trend:   store_trend_payload,
        crew:    store_crew_payload(range),
        costs:   store_costs_payload(range, prev_range),
        kpi:     store_kpi_payload
      }
    end
  end

  private

  def store_period_ranges(period)
    now = Time.current
    case period
    when 'today'
      cur = now.beginning_of_day..now.end_of_day
      [cur, (cur.begin - 1.day)..(cur.end - 1.day)]
    when '7d'
      start = 6.days.ago.beginning_of_day
      [start..now.end_of_day, (start - 7.days)..(start - 1.second)]
    when 'mtd'
      start = now.beginning_of_month
      prev_start = start - 1.month
      [start..now.end_of_day, prev_start..[prev_start + (now.end_of_day - start), start - 1.second].min]
    else
      start = 29.days.ago.beginning_of_day
      [start..now.end_of_day, (start - 30.days)..(start - 1.second)]
    end
  end

  # --- flow ----------------------------------------------------------------

  # The four documents in the order goods move, with the backlog between
  # them: gate entries nobody has racked yet, and gate passes nobody has
  # issued. Those two are standing figures (any age), not period ones — an
  # entry from last week that is still unracked is the point.
  def store_flow_payload(range, prev_range)
    gate_in  = OrderInwardItem.joins(:order_inward).where(order_inwards: { created_at: range })
    racked   = ColdStorageInwardItem.joins(:cold_storage_inward).where(cold_storage_inwards: { created_at: range })
    issued   = ColdStorageOutwardItem.joins(:cold_storage_outward).where(cold_storage_outwards: { created_at: range })
    gate_out = OrderOutwardItem.joins(:order_outward).where(order_outwards: { created_at: range })

    racked_prev = ColdStorageInwardItem.joins(:cold_storage_inward).where(cold_storage_inwards: { created_at: prev_range })
    issued_prev = ColdStorageOutwardItem.joins(:cold_storage_outward).where(cold_storage_outwards: { created_at: prev_range })

    unracked = OrderInward.where.not(id: ColdStorageInward.where.not(order_inward_id: nil).select(:order_inward_id))
    unissued = OrderOutward.where.not(id: ColdStorageOutward.where.not(order_outward_id: nil).select(:order_outward_id))

    {
      gate_in:        { docs: OrderInward.where(created_at: range).count, qty: gate_in.sum(:quantity).to_f.round },
      racked:         { docs: ColdStorageInward.where(created_at: range).count, qty: racked.sum(:stock_qty).to_f.round,
                        prev: racked_prev.sum(:stock_qty).to_f.round, lots: racked.count },
      issued:         { docs: ColdStorageOutward.where(created_at: range).count, qty: issued.sum(:stock_qty).to_f.round,
                        prev: issued_prev.sum(:stock_qty).to_f.round, lots: issued.count },
      gate_out:       { docs: OrderOutward.where(created_at: range).count, qty: gate_out.sum(:quantity).to_f.round },
      unracked:       { docs: unracked.count,
                        qty: OrderInwardItem.where(order_inward_id: unracked.select(:id)).sum(:quantity).to_f.round,
                        oldest: unracked.minimum(:created_at) },
      unissued:       { docs: unissued.count,
                        qty: OrderOutwardItem.where(order_outward_id: unissued.select(:id)).sum(:quantity).to_f.round,
                        oldest: unissued.minimum(:created_at) }
    }
  end

  # --- stock held ------------------------------------------------------------

  # Every lot with stock still in the rooms, as plain rows — the held,
  # ageing, rent and party panels all read this one list. A store holds a few
  # thousand open lots at most, so this is one query and Ruby grouping rather
  # than five aggregate queries that would each re-join the same tables.
  def store_held_lots
    ColdStorageInwardItem
      .joins(:cold_storage_inward)
      .where('cold_storage_inward_items.balance_qty > 0.005')
      .pluck('cold_storage_inward_items.id', 'cold_storage_inward_items.product_id',
             'cold_storage_inward_items.room_no', 'cold_storage_inward_items.balance_qty',
             'cold_storage_inward_items.rent_pandri', 'cold_storage_inwards.sys_user_id',
             'cold_storage_inwards.created_at')
      .map do |id, pid, room, bal, rate, party, at|
        { id: id, product_id: pid, room: room.to_s.strip.presence, held: bal.to_f,
          rate: rate.to_f, party_id: party, since: at&.to_date }
      end
  end

  def store_held_payload(lots)
    total = lots.sum { |l| l[:held] }

    rooms = lots.group_by { |l| l[:room] || '—' }.map do |room, ls|
      held = ls.sum { |l| l[:held] }
      { room: room, held: held.round, lots: ls.size, parties: ls.map { |l| l[:party_id] }.uniq.size,
        share: total.positive? ? (held / total * 100).round(1) : 0 }
    end
    rooms.sort_by! { |r| [r[:room] == '—' ? 1 : 0, r[:room].to_i, r[:room]] }

    titles = Product.with_deleted.where(id: lots.map { |l| l[:product_id] }.uniq).pluck(:id, :title).to_h
    products = lots.group_by { |l| l[:product_id] }.map do |pid, ls|
      { title: titles[pid] || 'Unspecified', held: ls.sum { |l| l[:held] }.round, lots: ls.size }
    end.sort_by { |p| -p[:held] }

    {
      total: total.round,
      lots: lots.size,
      parties: lots.map { |l| l[:party_id] }.uniq.size,
      rooms: rooms,
      products: products.first(8),
      products_more: [products.size - 8, 0].max
    }
  end

  def store_ageing_payload(lots)
    today = Date.current
    total = lots.sum { |l| l[:held] }
    buckets = STORE_AGE_BUCKETS.map do |from, to, label|
      ls = lots.select do |l|
        age = l[:since] ? (today - l[:since]).to_i : 0
        age >= from && (to.nil? || age <= to)
      end
      held = ls.sum { |l| l[:held] }
      { label: label, held: held.round, lots: ls.size, share: total.positive? ? (held / total * 100).round(1) : 0 }
    end
    ages = lots.filter_map { |l| l[:since] && (today - l[:since]).to_i }
    avg = total.positive? ? (lots.sum { |l| l[:held] * (l[:since] ? (today - l[:since]).to_i : 0) } / total).round : nil

    { buckets: buckets, oldest_days: ages.max, avg_days: avg }
  end

  # --- rent --------------------------------------------------------------------

  # Billed: rent on the lines issued in the period (ColdStorageOutward
  # #recalculate_rent! prices each line when it is issued).
  #
  # Building up: what the stock still held would be billed if it were issued
  # today — each lot's own rate (set at racking), else the rate this product
  # was last billed at, times the started periods since it came in. Monthly
  # for Jari-Booti and dry fruit, fortnightly for the rest, as the issue
  # screen bills. An estimate, and labelled as one: the real bill is priced at
  # issue, and a rate agreed later can differ.
  def store_rent_payload(lots, range, prev_range)
    billed = ColdStorageOutwardItem.joins(:cold_storage_outward).where(cold_storage_outwards: { created_at: range })
    billed_prev = ColdStorageOutwardItem.joins(:cold_storage_outward).where(cold_storage_outwards: { created_at: prev_range })
    received = ColdStorageOutward.where(created_at: range).sum(:amount).to_f

    rates = store_last_rates(lots.map { |l| l[:product_id] }.uniq)
    monthly = store_monthly_product_ids(lots.map { |l| l[:product_id] }.uniq)
    today = Date.current
    accrued = 0.0
    unpriced = 0
    lots.each do |l|
      rate = l[:rate].positive? ? l[:rate] : rates[l[:product_id]].to_f
      if rate.zero? || l[:since].nil?
        unpriced += 1
        next
      end
      days = (today - l[:since]).to_i + 1
      periods = (days.to_f / (monthly.include?(l[:product_id]) ? 30 : 15)).ceil
      l[:accrued] = rate * l[:held] * periods
      accrued += l[:accrued]
    end

    {
      billed: billed.sum(:total_pandri_bill).to_f,
      billed_prev: billed_prev.sum(:total_pandri_bill).to_f,
      received: received,
      accrued: accrued,
      unpriced_lots: unpriced
    }
  end

  # { product_id => the rent rate it was last billed at }.
  def store_last_rates(product_ids)
    return {} if product_ids.empty?

    latest = ColdStorageOutwardItem.where(product_id: product_ids).where('rent_pandri > 0')
                                   .group(:product_id).maximum(:id)
    ColdStorageOutwardItem.where(id: latest.values).pluck(:product_id, :rent_pandri).to_h
  end

  def store_monthly_product_ids(product_ids)
    Product.with_deleted.joins(:item_type)
           .where(id: product_ids, item_types: { code: ColdStorageOutward::MONTHLY_ITEM_CODES })
           .pluck(:id).to_set
  end

  # --- parties -------------------------------------------------------------

  # The parties holding the most stock, with how long their oldest lot has
  # sat and the rent building up on it (store_rent_payload fills :accrued on
  # each lot first). Old stock from one party is the collection conversation
  # the owner needs to have.
  def store_parties_payload(lots)
    today = Date.current
    names = SysUser.with_deleted.where(id: lots.map { |l| l[:party_id] }.uniq).pluck(:id, :name).to_h
    rows = lots.group_by { |l| l[:party_id] }.map do |pid, ls|
      oldest = ls.filter_map { |l| l[:since] }.min
      { id: pid, name: names[pid] || 'Unknown party', held: ls.sum { |l| l[:held] }.round, lots: ls.size,
        oldest_days: oldest ? (today - oldest).to_i : nil, accrued: ls.sum { |l| l[:accrued].to_f } }
    end
    rows.sort_by { |r| -r[:held] }.first(8)
  end

  # --- trend -----------------------------------------------------------------

  # Thirty days of stock racked in and issued out, as trailing 7-day averages
  # with the day's actual alongside (same reasoning as the kiln chart:
  # arrivals come in bursts, and raw daily bars read as noise).
  def store_trend_payload(days: 30, window: 7)
    first = Date.current - (days - 1)
    from = (first - (window - 1)).beginning_of_day

    in_by_day = ColdStorageInwardItem.joins(:cold_storage_inward)
                                     .where(cold_storage_inwards: { created_at: from..Time.current.end_of_day })
                                     .pluck('cold_storage_inwards.created_at', :stock_qty)
    out_by_day = ColdStorageOutwardItem.joins(:cold_storage_outward)
                                       .where(cold_storage_outwards: { created_at: from..Time.current.end_of_day })
                                       .pluck('cold_storage_outwards.created_at', :stock_qty)
    sum_by = ->(rows) { rows.each_with_object(Hash.new(0.0)) { |(t, q), h| h[t.to_date] += q.to_f } }
    ins = sum_by.(in_by_day)
    outs = sum_by.(out_by_day)

    dates = (from.to_date..Date.current).to_a
    avg = ->(h, d) { (0...window).sum { |k| h[d - k] } / window }
    shown = dates.last(days)

    {
      window: window,
      labels: shown.map { |d| d.strftime('%-d %b') },
      racked: shown.map { |d| ins[d].round },
      issued: shown.map { |d| outs[d].round },
      racked_avg: shown.map { |d| avg.(ins, d).round },
      issued_avg: shown.map { |d| avg.(outs, d).round }
    }
  end

  # --- headline cards ----------------------------------------------------------

  # Today against yesterday for the top cards, in the frame every dashboard
  # opens with (dashboard/pos/_summary_cards): what the store earned and what
  # it took in, where a shop shows its sales and purchases. Thirty days of
  # daily figures behind each for the sparklines.
  def store_kpi_payload
    today = Date.current
    days  = (today - 29..today).to_a
    rent = ColdStorageOutwardItem.joins(:cold_storage_outward)
                                 .where(cold_storage_outwards: { created_at: days.first.beginning_of_day..today.end_of_day })
                                 .pluck('cold_storage_outwards.created_at', :total_pandri_bill)
                                 .each_with_object(Hash.new(0.0)) { |(t, v), h| h[t.to_date] += v.to_f }
    racked = ColdStorageInwardItem.joins(:cold_storage_inward)
                                  .where(cold_storage_inwards: { created_at: days.first.beginning_of_day..today.end_of_day })
                                  .pluck('cold_storage_inwards.created_at', :stock_qty)
                                  .each_with_object(Hash.new(0.0)) { |(t, v), h| h[t.to_date] += v.to_f }
    count_on = ->(model, day) { model.where(created_at: day.all_day).count }

    {
      rent_today: rent[today], rent_yday: rent[today - 1],
      issues_today: count_on.(ColdStorageOutward, today), issues_yday: count_on.(ColdStorageOutward, today - 1),
      racked_today: racked[today], racked_yday: racked[today - 1],
      receipts_today: count_on.(ColdStorageInward, today), receipts_yday: count_on.(ColdStorageInward, today - 1),
      rent_series: days.map { |d| rent[d].round },
      racked_series: days.map { |d| racked[d].round }
    }
  end

  # --- running costs -----------------------------------------------------------

  # What the store spent in the period, by expense type. A cold store's
  # costs are mostly fixed (power for the compressors, generator fuel,
  # maintenance) while its rent income moves with the season, so the two are
  # shown side by side in the Rent section.
  def store_costs_payload(range, prev_range)
    by_type = ExpenseEntry.where(created_at: range).group(:expense_type_id).sum(:amount)
    titles = ExpenseType.where(id: by_type.keys).pluck(:id, :title).to_h
    rows = by_type.map { |id, amt| { title: titles[id] || 'Other', amount: amt.to_f } }
                  .select { |r| r[:amount].positive? }.sort_by { |r| -r[:amount] }
    { rows: rows, total: rows.sum { |r| r[:amount] },
      prev_total: ExpenseEntry.where(created_at: prev_range).sum(:amount).to_f }
  end

  # --- loading crew ------------------------------------------------------------

  # Carriage and loading owed to the loading crew on each document
  # (sync_loader_wages turns them into the staff member's salary lines).
  def store_crew_payload(range)
    sums = Hash.new { |h, k| h[k] = { wages: 0.0, docs: 0 } }
    [ColdStorageInward, ColdStorageOutward].each do |model|
      model.where(created_at: range).where.not(staff_id: nil).group(:staff_id)
           .pluck(:staff_id, Arel.sql('COALESCE(SUM(carriage),0) + COALESCE(SUM(loading),0)'), Arel.sql('COUNT(*)'))
           .each do |sid, wages, n|
        sums[sid][:wages] += wages.to_f
        sums[sid][:docs] += n.to_i
      end
    end
    names = Staff.where(id: sums.keys).pluck(:id, :name).to_h
    rows = sums.map { |sid, v| { name: names[sid] || 'Unknown', wages: v[:wages], docs: v[:docs] } }
               .sort_by { |r| -r[:wages] }
    { rows: rows.first(6), total: rows.sum { |r| r[:wages] } }
  end
end
