# frozen_string_literal: true

module V2
  module Analytics
    # Aggregates for the dashboard's analytics sections.
    #
    # One object rather than seven, because the panels share the same period
    # window and the same revenue/COGS join; splitting them would re-run that
    # join per panel. Every figure is computed from sale_items, purchase_items,
    # expense_entries, ledger_books or products -- nothing here is synthesised,
    # so a panel with no data renders empty rather than plausible-looking.
    #
    # Money is rounded at the edge, not in intermediate sums, so the section
    # totals still add up to the line items shown beneath them.
    #
    # Follows the existing V2::Analytics::*Payload convention: class method in,
    # plain hash out, no view logic.
    class FinancialOverviewPayload
      # Windows the period selector offers. :days is the lookback; the previous
      # period is the identically-sized window immediately before it, which is
      # what makes "vs previous" honest rather than a month-boundary artefact.
      PERIODS = {
        'today'  => { label: 'Today',     days: 1 },
        '7d'     => { label: '7 Days',    days: 7 },
        '30d'    => { label: '30 Days',   days: 30 },
        '3m'     => { label: '3 Months',  days: 90 },
        '12m'    => { label: '12 Months', days: 365 }
      }.freeze

      # Cached on the freshness of the underlying data, not a blind TTL: the key
      # carries the newest transaction/expense/ledger timestamp and the row
      # counts, so a new entry invalidates it on the next request instead of
      # leaving the dashboard stale for however long a TTL runs. Three cheap
      # indexed MAX/COUNT queries replace ~31 aggregates on a hit.
      #
      # The date is in the key because every window is relative to Date.current,
      # and the tenant is in it because the connection is per-tenant.
      def self.call(period: '30d', from: nil, to: nil)
        payload = new(period: period, from: from, to: to)
        Rails.cache.fetch(cache_key_for(payload.window_key), expires_in: 10.minutes) do
          payload.call
        end
      end

      # The earliest date a custom window may start, so a hand-edited URL
      # cannot ask for centuries of monthly buckets.
      EARLIEST = Date.new(2000, 1, 1)

      def self.cache_key_for(period)
        stamps = [Sale, Purchase, ExpenseEntry, LedgerBook].flat_map do |model|
          [model.maximum(:updated_at)&.to_i, model.count]
        end

        [
          'v2/analytics/financial_overview/v1',
          RequestStore.store[:company_type],
          # The branches and history floor being read: each sees its own
          # figures (BranchReadScope, HistoryReadScope).
          Array(Current.read_branch_ids).sort.join(','),
          Current.read_history_floor&.to_date&.iso8601,
          period,
          Date.current.to_s,
          *stamps
        ].join('/')
      rescue StandardError
        # A tenant missing one of these tables must not take the dashboard down;
        # fall back to a key that simply misses every time.
        "v2/analytics/financial_overview/v1/uncacheable/#{period}/#{Time.current.to_i}"
      end

      # period: a PERIODS key, or 'custom' with from/to (the dashboard hero's
      # Filter menu). A custom window with a missing or unparseable date falls
      # back to 30 days rather than raising. Either way the comparison is the
      # identically-sized window immediately before it.
      def initialize(period: '30d', from: nil, to: nil)
        custom = period.to_s == 'custom' && custom_window(from, to)
        if custom
          @period = 'custom'
          @from, @to = custom
          @days = (@to - @from).to_i + 1
        else
          @period = PERIODS.key?(period.to_s) ? period.to_s : '30d'
          @days   = PERIODS[@period][:days]
          @to     = Date.current
          @from   = @to - (@days - 1)
        end
        @prev_to   = @from - 1
        @prev_from = @prev_to - (@days - 1)
      end

      # Identifies the window for the cache key: a preset alone is enough
      # (the key already carries today's date), a custom range needs its dates.
      def window_key
        @period == 'custom' ? "custom/#{@from}/#{@to}" : @period
      end

      def label
        return PERIODS[@period][:label] unless @period == 'custom'

        same_year = @from.year == @to.year
        "#{@from.strftime(same_year ? '%-d %b' : '%-d %b %Y')} – #{@to.strftime('%-d %b %Y')}"
      end

      # Same window as the dashboard Filter / Financial overview, without
      # running the aggregates. KPI cards use this so their figures match the
      # selected period.
      def window_info
        {
          period: @period,
          period_label: label,
          days: @days,
          from: @from,
          to: @to,
          prev_from: @prev_from,
          prev_to: @prev_to
        }
      end

      def self.window_info(period: '30d', from: nil, to: nil)
        new(period: period, from: from, to: to).window_info
      end

      def call
        # Each section is computed once and threaded into the next: insights
        # references five of them, and recomputing those cost 30 extra queries
        # for figures already in hand.
        sections = {
          overview:      overview,
          trend:         trend,
          sales:         sales_section,
          expenses:      expense_section,
          profitability: profitability,
          inventory:     inventory,
          receivables:   receivables,
          purchases:     purchase_section
        }

        {
          period:       @period,
          period_label: label,
          periods:      PERIODS,
          days:         @days,
          range:        { from: @from, to: @to },
          insights:     insights(sections)
        }.merge(sections)
      end

      private

      attr_reader :days, :from, :to, :prev_from, :prev_to

      # [from, to] clamped to EARLIEST..today and put in order, or nil.
      def custom_window(from, to)
        a = Date.iso8601(from.to_s)
        b = Date.iso8601(to.to_s)
        a, b = b, a if a > b
        today = Date.current
        a = a.clamp(EARLIEST, today)
        b = b.clamp(EARLIEST, today)
        [a, b]
      rescue ArgumentError, Date::Error
        nil
      end

      # --- shared scopes --------------------------------------------------

      def sale_items(a, b)
        SaleItem
          .joins(:sale)
          .where(sales: { kind: 'Sale' })
          .where(sales: { created_at: range(a, b) })
      end

      def purchase_items(a, b)
        PurchaseItem
          .joins(:purchase)
          .where(purchases: { kind: 'Purchase' })
          .where(purchases: { created_at: range(a, b) })
      end

      def expenses(a, b)
        ExpenseEntry.where(created_at: range(a, b))
      end

      def range(a, b)
        a.beginning_of_day..b.end_of_day
      end

      # A percentage is only meaningful when the prior period is a real
      # baseline. Against a near-empty previous window any change computes to a
      # huge number that says nothing about the business -- comparing this year
      # to a month of partial history produced "+1768.8%". Below the floor the
      # change is nil and the view renders a dash instead, which is the honest
      # answer to "compared with what?".
      COMPARISON_FLOOR = 0.15 # previous must be >= 15% of current

      def pct_change(current, previous)
        return nil if previous.nil? || previous.to_f.zero?
        return nil if current.to_f.positive? &&
                      previous.to_f < (current.to_f * COMPARISON_FLOOR)

        (((current - previous) / previous.to_f) * 100).round(1)
      end

      # --- section 01: executive overview ---------------------------------

      # Memoised: profitability reads the same figures, and recomputing them
      # meant a second pass over the revenue/COGS join.
      def overview
        @overview ||= build_overview
      end

      def build_overview
        rev   = sale_items(from, to).sum(:total_sale_price).to_f
        cogs  = sale_items(from, to).sum(:total_cost_price).to_f
        exp   = expenses(from, to).sum(:amount).to_f

        p_rev  = sale_items(prev_from, prev_to).sum(:total_sale_price).to_f
        p_cogs = sale_items(prev_from, prev_to).sum(:total_cost_price).to_f
        p_exp  = expenses(prev_from, prev_to).sum(:amount).to_f

        gross     = rev - cogs
        net       = gross - exp
        p_gross   = p_rev - p_cogs
        p_net     = p_gross - p_exp

        {
          revenue:  metric(rev, p_rev),
          expenses: metric(exp, p_exp),
          profit:   metric(net, p_net),
          gross_profit: metric(gross, p_gross),
          cogs:     metric(cogs, p_cogs),
          gross_margin: rev.positive? ? ((gross / rev) * 100).round(1) : 0.0,
          net_margin:   rev.positive? ? ((net / rev) * 100).round(1) : 0.0
        }
      end

      def metric(current, previous)
        { value: current.round(2), previous: previous.round(2),
          change: pct_change(current, previous) }
      end

      # Daily buckets for short windows, monthly once a day-by-day line would be
      # unreadable. Zero-filled so the axis is continuous and a quiet day reads
      # as a dip rather than vanishing.
      def trend
        monthly = days > 92
        buckets = monthly ? month_buckets : day_buckets

        rev = bucketed(sale_items(from, to), :total_sale_price, monthly)
        cog = bucketed(sale_items(from, to), :total_cost_price, monthly)
        exp = bucketed_expenses(monthly)

        {
          granularity: monthly ? 'month' : 'day',
          labels:  buckets.map { |k| bucket_label(k, monthly) },
          revenue: buckets.map { |k| (rev[k] || 0).to_f.round(2) },
          expenses: buckets.map { |k| (exp[k] || 0).to_f.round(2) },
          profit:  buckets.map { |k| ((rev[k] || 0).to_f - (cog[k] || 0).to_f - (exp[k] || 0).to_f).round(2) }
        }
      end

      def day_buckets
        (from..to).map { |d| d.strftime('%Y-%m-%d') }
      end

      def month_buckets
        m = from.beginning_of_month
        out = []
        while m <= to
          out << m.strftime('%Y-%m')
          m = m.next_month
        end
        out
      end

      def bucket_label(key, monthly)
        monthly ? Date.parse("#{key}-01").strftime('%b %y') : Date.parse(key).strftime('%-d %b')
      end

      def bucketed(scope, column, monthly)
        fmt = monthly ? '%Y-%m' : '%Y-%m-%d'
        scope.group(Arel.sql("DATE_FORMAT(sales.created_at, '#{fmt}')")).sum(column)
      end

      def bucketed_expenses(monthly)
        fmt = monthly ? '%Y-%m' : '%Y-%m-%d'
        expenses(from, to).group(Arel.sql("DATE_FORMAT(expense_entries.created_at, '#{fmt}')")).sum(:amount)
      end

      # --- section 02: sales ----------------------------------------------

      def sales_section
        by_cat = sale_items(from, to)
                 .joins(product: :product_category)
                 .group('product_categories.title')
                 .sum(:total_sale_price)
        total = by_cat.values.sum.to_f

        {
          by_category: by_cat.sort_by { |_, v| -v }.map do |title, value|
            { name: title, value: value.to_f.round(2),
              share: total.positive? ? ((value / total) * 100).round(1) : 0.0 }
          end,
          top_products: top_products
        }
      end

      # Ranked table rather than a bar chart: units, revenue, growth and margin
      # are four different scales, and a table is the honest way to show them
      # side by side.
      def top_products
        cur = sale_items(from, to).group(:product_id)
        rev = cur.sum(:total_sale_price)
        cst = cur.sum(:total_cost_price)
        qty = cur.sum(:quantity)
        prv = sale_items(prev_from, prev_to).group(:product_id).sum(:total_sale_price)

        titles = Product.where(id: rev.keys).pluck(:id, :title).to_h

        rev.sort_by { |_, v| -v }.first(8).map do |pid, revenue|
          cost   = cst[pid].to_f
          margin = revenue.to_f.positive? ? (((revenue - cost) / revenue) * 100).round(1) : 0.0
          {
            name:    titles[pid] || "##{pid}",
            units:   qty[pid].to_f.round,
            revenue: revenue.to_f.round(2),
            growth:  pct_change(revenue.to_f, prv[pid].to_f),
            margin:  margin
          }
        end
      end

      # --- section 03: expenses -------------------------------------------

      def expense_section
        cur = expenses(from, to).joins(:expense_type)
                                .group('expense_types.title').sum(:amount)
        prv = expenses(prev_from, prev_to).joins(:expense_type)
                                          .group('expense_types.title').sum(:amount)
        total = cur.values.sum.to_f

        rows = cur.sort_by { |_, v| -v }.map do |title, value|
          { name: title, value: value.to_f.round(2),
            share: total.positive? ? ((value / total) * 100).round(1) : 0.0,
            change: pct_change(value.to_f, prv[title].to_f) }
        end

        { total: total.round(2), breakdown: rows,
          movers: rows.reject { |r| r[:change].nil? }
                      .sort_by { |r| -r[:change].abs }.first(4) }
      end

      # --- section 04: profitability --------------------------------------

      # Waterfall: revenue down to net profit, each step signed so the view can
      # render it without knowing the accounting.
      def profitability
        o = overview
        rev   = o[:revenue][:value]
        cogs  = o[:cogs][:value]
        opex  = o[:expenses][:value]
        gross = rev - cogs
        net   = gross - opex

        {
          steps: [
            { label: 'Gross Revenue',      value: rev,     kind: 'total' },
            { label: 'Cost of Goods Sold', value: -cogs,   kind: 'negative' },
            { label: 'Gross Profit',       value: gross,   kind: 'subtotal' },
            { label: 'Operating Expenses', value: -opex,   kind: 'negative' },
            { label: 'Net Profit',         value: net,     kind: 'total' }
          ],
          gross_margin: o[:gross_margin],
          net_margin:   o[:net_margin],
          profit_change: o[:profit][:change]
        }
      end

      # --- section 05: inventory ------------------------------------------

      def inventory
        sold = sale_items(from, to).group(:product_id).sum(:quantity)
        rows = Product.where('code IS NOT NULL').limit(200).map do |p|
          stock = p.stock.to_f
          units = sold[p.id].to_f
          value = stock * p.cost.to_f
          # Turnover over the window: units shipped against units on hand.
          turn  = stock.positive? ? (units / stock).round(2) : 0.0
          {
            id: p.id, name: p.title, stock: stock.round,
            units: units.round, value: value.round(2), turnover: turn,
            status: stock_status(p, stock)
          }
        end

        {
          total_value: rows.sum { |r| r[:value] }.round(2),
          low_stock:   rows.count { |r| r[:status] == 'Low' },
          critical:    rows.count { |r| r[:status] == 'Critical' },
          turnover:    rows.sum { |r| r[:turnover] }.fdiv([rows.size, 1].max).round(2),
          fast_moving: rows.sort_by { |r| -r[:turnover] }.first(5),
          slow_moving: rows.select { |r| r[:stock].positive? }
                           .sort_by { |r| r[:turnover] }.first(5),
          rows: rows.sort_by { |r| -r[:value] }.first(10)
        }
      end

      # Uses the product's own minimum where set, so "Low" means low for that
      # product rather than low against an arbitrary global number.
      def stock_status(product, stock)
        floor = product.minimum.to_f
        floor = 20.0 unless floor.positive?
        return 'Critical' if stock <= (floor * 0.5)
        return 'Low'      if stock <= floor

        'Healthy'
      end

      # --- section 06: receivables ----------------------------------------

      # Aged off the ledger entry that created the balance. Buckets are the
      # standard 30/60/90 the finance side already reports on.
      def receivables
        debtors = SysUser.where('balance < 0')
        total   = debtors.sum(:balance).abs.to_f

        aging = { 'Current' => 0.0, '1–30 Days' => 0.0, '31–60 Days' => 0.0,
                  '61–90 Days' => 0.0, '90+ Days' => 0.0 }

        LedgerBook.where(sys_user_id: debtors.select(:id))
                  .pluck(:created_at, :credit, :debit).each do |created, credit, debit|
          next if created.nil?

          amount = (debit.to_f - credit.to_f)
          next unless amount.positive?

          age = (Date.current - created.to_date).to_i
          key = case age
                when 0        then 'Current'
                when 1..30    then '1–30 Days'
                when 31..60   then '31–60 Days'
                when 61..90   then '61–90 Days'
                else               '90+ Days'
                end
          aging[key] += amount
        end

        aging_total = aging.values.sum
        overdue = aging.reject { |k, _| k == 'Current' }.values.sum

        {
          total: total.round(2),
          overdue: overdue.round(2),
          payable: SysUser.where('balance > 0').sum(:balance).to_f.round(2),
          avg_collection_days: avg_collection_days,
          aging: aging.map do |bucket, value|
            { bucket: bucket, value: value.round(2),
              share: aging_total.positive? ? ((value / aging_total) * 100).round(1) : 0.0 }
          end,
          top_customers: top_customers
        }
      end

      def avg_collection_days
        rows = LedgerBook.joins(:sys_user).where('sys_users.balance < 0')
                         .where.not(created_at: nil).limit(500).pluck(:created_at)
        return 0 if rows.empty?

        (rows.sum { |c| (Date.current - c.to_date).to_i } / rows.size.to_f).round
      end

      def top_customers
        rev = sale_items(from, to)
              .group('sales.sys_user_id')
              .sum(:total_sale_price)
        names = SysUser.where(id: rev.keys).pluck(:id, :name).to_h
        bal   = SysUser.where(id: rev.keys).pluck(:id, :balance).to_h

        rev.sort_by { |_, v| -v }.first(6).map do |uid, value|
          { name: names[uid] || "##{uid}", revenue: value.to_f.round(2),
            balance: bal[uid].to_f.round(2) }
        end
      end

      # --- section 07: purchases ------------------------------------------

      def purchase_section
        cur = purchase_items(from, to).sum(:total_cost_price).to_f
        prv = purchase_items(prev_from, prev_to).sum(:total_cost_price).to_f
        rev = sale_items(from, to).sum(:total_sale_price).to_f

        spend = purchase_items(from, to)
                .group('purchases.sys_user_id')
                .sum(:total_cost_price)
        names = SysUser.where(id: spend.keys).pluck(:id, :name).to_h

        {
          total: metric(cur, prv),
          sales_total: rev.round(2),
          difference: (rev - cur).round(2),
          ratio: rev.positive? ? ((cur / rev) * 100).round(1) : 0.0,
          top_suppliers: spend.sort_by { |_, v| -v }.first(6).map do |uid, value|
            { name: names[uid] || "##{uid}", value: value.to_f.round(2),
              share: cur.positive? ? ((value / cur) * 100).round(1) : 0.0 }
          end
        }
      end

      # --- insights --------------------------------------------------------

      # Statements of fact derived from the figures above, each one only emitted
      # when its underlying numbers exist. No advice, no encouragement -- if
      # nothing is notable the list is empty and the panel hides itself.
      def insights(sections)
        out = []
        o = sections[:overview]
        s = sections[:sales]
        p = sections[:purchases]
        e = sections[:expenses]
        r = sections[:receivables]
        inv = sections[:inventory]

        if o[:revenue][:change]
          dir = o[:revenue][:change].negative? ? 'decreased' : 'increased'
          out << "Revenue #{dir} #{o[:revenue][:change].abs}% versus the previous #{days} days."
        end

        if (top = s[:by_category].first) && top[:share] >= 15
          out << "#{top[:name]} generated #{top[:share]}% of sales revenue."
        end

        if p[:total][:change] && o[:revenue][:change] && p[:total][:change] > o[:revenue][:change]
          out << 'Purchases grew faster than sales this period.'
        end

        if (mover = e[:movers].first) && mover[:change]
          dir = mover[:change].negative? ? 'fell' : 'rose'
          out << "#{mover[:name]} #{dir} #{mover[:change].abs}% against the previous period."
        end

        aged = r[:aging].select { |a| ['61–90 Days', '90+ Days'].include?(a[:bucket]) }
                        .sum { |a| a[:value] }
        if r[:total].positive? && aged.positive?
          out << "#{((aged / r[:total]) * 100).round(1)}% of receivables are over 60 days old."
        end

        if (conc = inv[:rows].first(3).sum { |x| x[:value] }).positive? &&
           (tv = inv[:total_value]).positive?
          out << "3 products account for #{((conc / tv) * 100).round(1)}% of inventory value."
        end

        out.first(5)
      end
    end
  end
end
