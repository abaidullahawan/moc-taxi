# frozen_string_literal: true

# Dashboard payload for brick-kiln (batha) tenants.
#
# A kiln's product moves through stages before it can be sold, and each stage
# is recorded by a different crew on a different screen:
#
#   Pathair  (1st department)  moulders shape green bricks and tiles
#   Khakar   (2nd department)  carriers move them to the kiln, yard or chapa
#   Bharai / Jalai             loading and firing, as ProductionCycles
#   Nakasi   (3rd department)  unloaders take fired stock out, by grade
#
# The POS dashboard knows none of this. It reads invoices, which on a kiln
# only capture the final sale, so production — the thing the owner actually
# manages day to day — never appeared on it.
#
# Departments are identified by POSITION, not title. DailyBooksController,
# SalaryDetail#create_total_balance and the legacy dashboard block all treat
# Department.first as Pathair, .second as Khakar and .third as Nakasi, and
# titles are free text (they read "D-1".."D-4" on the dev tenant). Matching on
# a title here would disagree with the screens that write the data.
#
# Bharai and Jalai have no entry screen in this app any more — the
# production_cycles controller is gone, though its route helpers are still
# referenced from two daily_books views. Tenants that recorded cycles before
# that still have the rows, so those stages are shown only when any exist
# rather than as a permanent row of zeros.
module DashboardBatha
  extend ActiveSupport::Concern

  # Period windows for the production figures. Kilns are managed by the day
  # and the month, so those are the anchors; 7d/30d give a rolling view that
  # does not reset to nothing on the 1st.
  BATHA_PERIODS = {
    'today' => 'Today',
    '7d'    => '7 days',
    '30d'   => '30 days',
    'mtd'   => 'This month'
  }.freeze

  BATHA_DEFAULT_PERIOD = '30d'

  def dashboard_batha?
    DashboardHelper::DASHBOARD_SCOPE_BY_SYS_TYPE[pos_setting_sys_type] == 'batha_production'
  end

  # Cached for five minutes, keyed on tenant, period and day. Production is
  # entered in batches (a crew's day is posted at once), so a short cache
  # never hides more than one batch, and the day in the key stops a 'today'
  # window computed at 23:58 being served after midnight.
  def batha_dashboard_payload(period)
    period = BATHA_PERIODS.key?(period.to_s) ? period.to_s : BATHA_DEFAULT_PERIOD

    Rails.cache.fetch(
      ['dashboard/batha/v1', RequestStore.store[:company_type], period, Date.current.iso8601],
      expires_in: 5.minutes
    ) do
      range, prev_range = batha_period_ranges(period)
      depts = batha_departments

      {
        period:      period,
        range:       range,
        departments: depts,
        pathair:     batha_pathair_payload(depts[:pathair], range, prev_range),
        khakar:      batha_khakar_payload(depts[:khakar], range, prev_range),
        nakasi:      batha_nakasi_payload(depts[:nakasi], range, prev_range),
        firing:      batha_firing_payload(range),
        stock:       batha_stock_payload(depts[:pathair]),
        trend:       batha_trend_payload(depts),
        moulders:    batha_moulder_payload(depts[:pathair], range),
        labour:      batha_labour_payload(depts, range)
      }
    end
  end

  private

  # [current, previous] as Time ranges of equal length, so the deltas compare
  # like with like. 'mtd' compares against the same days of last month rather
  # than the whole of it — the 5th against a full month would always read as
  # a collapse.
  def batha_period_ranges(period)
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

  def batha_departments
    ids = Department.order(:id).limit(4).pluck(:id)
    { pathair: ids[0], khakar: ids[1], nakasi: ids[2], other: ids[3] }
  end

  # Salary details belonging to one department's daily books.
  #
  # Dated on salary_details.created_at for every stage. DailyBook's callbacks
  # copy the book's date onto its details (book_date for Pathair, created_at
  # for the rest), so this one column carries the right day for all three
  # without branching on department.
  def batha_details(dept_id)
    return SalaryDetail.none if dept_id.nil?

    SalaryDetail.joins(:daily_book).where(daily_books: { department_id: dept_id })
  end

  # Titles for bricks / tiles keyed by id. Read from RawProduct rather than
  # assumed, because the id→kind mapping (first = brick, second = tile) is a
  # convention of the entry forms, not something the schema enforces.
  def batha_raw_titles
    @batha_raw_titles ||= RawProduct.order(:id).pluck(:id, :title).to_h
  end

  def batha_by_raw(scope, column)
    scope.group(:raw_product_id).sum(column).filter_map do |id, qty|
      next if qty.to_f.zero?

      { title: batha_raw_titles[id] || 'Unspecified', quantity: qty.to_f.round }
    end.sort_by { |r| -r[:quantity] }
  end

  # Moulding. `quantity` is the moulded count and `extra` is what broke on the
  # ground; the Pathair form computes "ready for khakar" as the difference.
  # raw_quantity ("kachi") is a hidden, blank field on current entries, so it
  # is not used — the legacy dashboard read it and showed zeros.
  def batha_pathair_payload(dept_id, range, prev_range)
    cur  = batha_details(dept_id).where(salary_details: { created_at: range })
    prev = batha_details(dept_id).where(salary_details: { created_at: prev_range })

    moulded = cur.sum('salary_details.quantity').to_f
    broken  = cur.sum('salary_details.extra').to_f

    {
      moulded:      moulded.round,
      prev_moulded: prev.sum('salary_details.quantity').to_f.round,
      broken:       broken.round,
      broken_pct:   moulded.positive? ? ((broken / moulded) * 100).round(1) : nil,
      by_raw:       batha_by_raw(cur, 'salary_details.quantity'),
      wages:        cur.sum('salary_details.amount').to_f,
      books:        cur.distinct.count('daily_books.id')
    }
  end

  # Carrying. khakar_quanity is what was picked up, khakar_remaning what was
  # set down, and transaction_location says where: into the kiln for loading
  # (bhari), onto the drying yard (stock) or to the chapa. The split by
  # destination is the useful figure — it says whether today's carrying fed
  # the kiln or just moved bricks to the yard.
  def batha_khakar_payload(dept_id, range, prev_range)
    cur  = batha_details(dept_id).where(salary_details: { created_at: range })
    prev = batha_details(dept_id).where(salary_details: { created_at: prev_range })

    labels = { 'bhari' => 'To kiln (Bharai)', 'stock' => 'To yard (Stock)', 'chapa' => 'To Chapa' }
    by_dest = cur.group('salary_details.transaction_location').sum('salary_details.khakar_remaning')
    # transaction_location is an integer enum; the grouped sum comes back keyed
    # on the raw integer, not the enum name.
    names = SalaryDetail.transaction_locations.invert

    destinations = labels.map do |key, label|
      qty = by_dest.sum { |k, v| (names[k] || k).to_s == key ? v.to_f : 0 }
      { key: key, title: label, quantity: qty.round }
    end

    {
      picked:       cur.sum('salary_details.khakar_quanity').to_f.round,
      delivered:    cur.sum('salary_details.khakar_remaning').to_f.round,
      prev_delivered: prev.sum('salary_details.khakar_remaning').to_f.round,
      broken:       cur.sum('salary_details.khakar_wast').to_f.round,
      from_pathair: cur.where.not(salary_details: { staff_pathera_id: nil }).sum('salary_details.khakar_quanity').to_f.round,
      from_stock:   cur.where(salary_details: { staff_pathera_id: nil }).sum('salary_details.khakar_quanity').to_f.round,
      destinations: destinations,
      by_raw:       batha_by_raw(cur, 'salary_details.khakar_remaning'),
      wages:        cur.sum('salary_details.amount').to_f + cur.sum('salary_details.khakar_credit').to_f
    }
  end

  # Unloading. The graded counts live in salary_detail_product_quantities
  # (one row per product per worker); salary_details.quantity is their sum,
  # kept in step by DailyBook#modify_quantity. Rohra — broken pieces sold by
  # volume — is recorded on the book itself.
  def batha_nakasi_payload(dept_id, range, prev_range)
    cur  = batha_details(dept_id).where(salary_details: { created_at: range })
    prev = batha_details(dept_id).where(salary_details: { created_at: prev_range })

    by_product = SalaryDetailProductQuantity
                 .joins(salary_detail: :daily_book)
                 .where(daily_books: { department_id: dept_id }, salary_details: { created_at: range })
                 .group(:product_id).sum(:quantity)
    titles = Product.with_deleted.where(id: by_product.keys).pluck(:id, :title).to_h

    grades = by_product.filter_map do |id, qty|
      next if qty.to_f.zero?

      { title: titles[id] || 'Unspecified', quantity: qty.to_f.round }
    end.sort_by { |r| -r[:quantity] }

    books = dept_id ? DailyBook.where(department_id: dept_id, created_at: range) : DailyBook.none

    {
      unloaded:      cur.sum('salary_details.quantity').to_f.round,
      prev_unloaded: prev.sum('salary_details.quantity').to_f.round,
      grades:        grades,
      rohra:         books.sum(:brick_rohra).to_i + books.sum(:tile_rohra).to_i,
      wages:         cur.sum('salary_details.amount').to_f
    }
  end

  # Loading and firing, from ProductionCycle. nil when the tenant has never
  # recorded a cycle, so the view can leave the stages out instead of showing
  # permanent zeros for screens nobody can reach.
  def batha_firing_payload(range)
    return nil unless ProductionCycle.exists?

    # A cycle's status is where it is NOW (bhari → jalai → nakasi), not what
    # happened in the window. So loading is read off the blocks' own dates
    # whatever the cycle has moved on to, and "fired" is every cycle that has
    # reached the fire — a finished cycle sits at nakasi, and filtering on
    # jalai alone would drop every completed firing from the figures.
    fired_statuses = ProductionCycle.statuses.values_at('jalai', 'nakasi')
    loaded = ProductionBlock.where(date: range)
    fired = ProductionCycle.where(status: fired_statuses)
                           .where(start_date: range.begin.to_date..range.end.to_date)

    bricks = fired.sum(:total_bricks).to_f
    cost   = fired.sum(:total_cost).to_f

    recent = ProductionCycle.where(status: fired_statuses)
                            .order(start_date: :desc, id: :desc).limit(6).map do |c|
      {
        code: c.code.presence || "##{c.id}",
        status: c.status,
        date: c.start_date,
        lines: c.lines.to_i,
        bricks: c.total_bricks.to_f.round,
        cost: c.total_cost.to_f,
        per_thousand: c.total_bricks.to_f.positive? ? (c.total_cost.to_f / c.total_bricks.to_f * 1000).round : nil,
        per_ton: c.per_ton_bricks.to_f.positive? ? c.per_ton_bricks.to_f.round : nil
      }
    end

    {
      loaded:       loaded.sum(:bricks_quantity).to_i + loaded.sum(:tiles_quantity).to_i,
      chambers:     loaded.count,
      fired:        bricks.round,
      cycles:       fired.count,
      cost:         cost,
      per_thousand: bricks.positive? ? (cost / bricks * 1000).round : nil,
      recent:       recent
    }
  end

  # Where the product is right now, stage by stage. These are running
  # balances kept on RawProduct by DailyBooksController (first_stock grows
  # when khakar set down at the kiln, second_stock for the yard, third_stock
  # for the chapa; nakasi_stock is what the unloaders draw from), plus what
  # moulders have made that no carrier has collected yet.
  #
  # Standing figures, not period ones — the period selector does not apply.
  def batha_stock_payload(pathair_id)
    on_ground = batha_details(pathair_id)
                .where('salary_details.pather_remaning_quanity > 0')
                .group(:raw_product_id).sum('salary_details.pather_remaning_quanity')

    rows = RawProduct.order(:id).map do |rp|
      {
        title:  rp.title,
        ground: on_ground[rp.id].to_i,
        yard:   rp.second_stock.to_i,
        chapa:  rp.third_stock.to_i,
        kiln:   rp.first_stock.to_i,
        fired:  rp.nakasi_stock.to_i
      }
    end

    # Saleable stock: products Nakasi books into (they carry a raw_product_id).
    finished = Product.where.not(raw_product_id: nil).order(stock: :desc).limit(8)
                      .pluck(:id, :title, :stock)
                      .map { |id, title, stock| { id: id, title: title, stock: stock.to_f.round } }

    { rows: rows, finished: finished }
  end

  # Thirty days of throughput for the three recorded stages, as a trailing
  # 7-day average per day, with the raw daily figure alongside.
  #
  # Averaged because the raw series is unreadable as a chart: kilns stop one
  # day a week and Nakasi runs in batches, so each line drops to zero every
  # few days and three of them drawn together read as noise. A 7-day window
  # always holds exactly one rest day, so the average is steady and the gap
  # between the lines — the backlog building between stages — is what shows.
  # The raw figures stay in the payload for the tooltip and the table view.
  #
  # The query reaches back window-1 extra days so the first plotted point is
  # a full seven-day average, not a partial one that starts low.
  def batha_trend_payload(depts, days: 30, window: 7)
    span  = days + window - 1
    start = (span - 1).days.ago.beginning_of_day
    day   = Arel.sql('DATE(salary_details.created_at)')

    raw = {
      moulded:  batha_details(depts[:pathair]).where(salary_details: { created_at: start.. }).group(day).sum('salary_details.quantity'),
      carried:  batha_details(depts[:khakar]).where(salary_details: { created_at: start.. }).group(day).sum('salary_details.khakar_remaning'),
      unloaded: batha_details(depts[:nakasi]).where(salary_details: { created_at: start.. }).group(day).sum('salary_details.quantity')
    }.transform_values { |h| h.transform_keys(&:to_date) }

    all_dates = (0...span).map { |i| (start + i.days).to_date }
    daily = raw.transform_values { |h| all_dates.map { |d| h[d].to_f.round } }
    shown = (window - 1)...span

    payload = { labels: all_dates[shown].map { |d| d.strftime('%-d %b') }, window: window }
    daily.each do |key, values|
      payload[key] = values[shown]
      payload[:"#{key}_avg"] = shown.map { |i| (values[(i - window + 1)..i].sum / window.to_f).round }
    end
    payload
  end

  # Moulders ranked by output in the period, with their breakage rate. The
  # rate is what separates a productive moulder from a careless one — raw
  # output alone rewards both.
  def batha_moulder_payload(dept_id, range, limit: 8)
    rows = batha_details(dept_id)
           .where(salary_details: { created_at: range })
           .group('salary_details.staff_id')
           .pluck(Arel.sql('salary_details.staff_id'),
                  Arel.sql('SUM(salary_details.quantity)'),
                  Arel.sql('SUM(salary_details.extra)'))
           .select { |_, q, _| q.to_f.positive? }
           .sort_by { |_, q, _| -q.to_f }
           .first(limit)

    names = Staff.with_deleted.where(id: rows.map(&:first)).pluck(:id, :name, :father)
                 .to_h { |id, n, f| [id, [n, f].compact_blank.join(' ')] }

    rows.map do |staff_id, qty, broken|
      {
        id: staff_id,
        name: names[staff_id].presence || 'Unknown',
        moulded: qty.to_f.round,
        broken_pct: qty.to_f.positive? ? ((broken.to_f / qty.to_f) * 100).round(1) : nil
      }
    end
  end

  # Crew size, what each crew earned in the period, and where each crew's
  # running balance stands.
  #
  # A worker's balance is ledger credit minus debit (Staff#get_balance).
  # staffs.balance is not added: it caches that same figure, so adding it
  # double-counted.
  # Positive means the kiln owes them wages; negative is an advance (peshgi)
  # the worker still owes — on a kiln that second figure is usually the
  # larger and the one the owner watches, so the two are kept apart rather
  # than netted into one number that hides both.
  def batha_labour_payload(depts, range)
    ledger = StaffLedgerBook.group(:staff_id)
                            .sum(Arel.sql('COALESCE(credit,0) - COALESCE(debit,0)'))

    staff = Staff.where(department_id: depts.values.compact)
                 .pluck(:id, :department_id, :staff_type)

    earned = {
      depts[:pathair] => batha_details(depts[:pathair]).where(salary_details: { created_at: range }).sum('salary_details.amount').to_f,
      depts[:khakar]  => batha_details(depts[:khakar]).where(salary_details: { created_at: range })
                                                      .sum(Arel.sql('COALESCE(salary_details.amount,0) + COALESCE(salary_details.khakar_credit,0)')).to_f,
      depts[:nakasi]  => batha_details(depts[:nakasi]).where(salary_details: { created_at: range }).sum('salary_details.amount').to_f
    }

    crews = [[:pathair, 'Pathair'], [:khakar, 'Khakar'], [:nakasi, 'Nakasi'], [:other, 'Other staff']]
    rows = crews.filter_map do |key, label|
      id = depts[key]
      next if id.nil?

      members = staff.select { |_, d, _| d == id }
      nets = members.map { |sid, _, _| ledger[sid].to_f }

      {
        key: key,
        title: label,
        active: members.count { |_, _, type| type.to_s == 'active' || type == 0 },
        headcount: members.size,
        earned: earned[id].to_f,
        owed: nets.select(&:positive?).sum,
        advances: nets.select(&:negative?).sum.abs
      }
    end

    {
      rows: rows,
      owed: rows.sum { |r| r[:owed] },
      advances: rows.sum { |r| r[:advances] },
      earned: rows.sum { |r| r[:earned] }
    }
  end
end
