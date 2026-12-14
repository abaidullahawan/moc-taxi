# frozen_string_literal: true

module V2
  module Analytics
    # JSON for the v2 Sales summary AND the Stock / Inventory (Products)
    # summary, which reads the same payload.
    #
    # Every dated figure is for ONE date range — the page's hero picker, a
    # SummaryRange built from ?range= (or from/to). Totals cover the range and
    # carry the previous period's figures for the deltas; charts are bucketed
    # to the range; rankings and splits are limited to it. There are no
    # per-panel period tabs.
    #
    # Stock figures (stock on hand, stock health, stock distribution) are
    # snapshots of now, not dated activity, so they ignore the range.
    class SalesDashboardPayload
      TOP_LIMIT = 10

      def self.call(request_params: {})
        new(request_params: request_params).call
      end

      def initialize(request_params: {})
        @params = request_params
      end

      def range
        @range ||= SummaryRange.from_params(@params, earliest: -> { sale_details.minimum(:created_at) })
      end

      def call
        sales = range.series(sale_details, 'sales.created_at',
                             'COALESCE(SUM(sales.total_bill), 0)')
        units = range.series(sale_items, 'sales.created_at',
                             'COALESCE(SUM(sale_items.quantity), 0)')
        line_value = range.series(sale_items, 'sales.created_at',
                                  'COALESCE(SUM(sale_items.total_sale_price), 0)')
        {
          range: range.to_h,
          report: report_kpis,
          # Performance: sales value per bucket against the period before.
          comparison: comparison(sales),
          # Sales & Payment Recovery: billed against payments received.
          recovery: {
            categories: range.labels,
            sales: sales,
            payments: range.series(Payment.excluding_bill_accounts, 'payments.created_at', 'COALESCE(SUM(payments.credit), 0)')
          },
          # Products page "Movement": units and line value per bucket.
          movement: { categories: range.labels, units: units, value: line_value },
          customers: customers_new_vs_returning,
          sales_by_category: sales_by('product_categories', 'product_category_id', 'Uncategorized'),
          sales_by_subcategory: sales_by('product_sub_categories', 'product_sub_category_id', 'Other'),
          top_products: {
            ranked: top_products_ranked,
            by_bucket: best_product_by_bucket
          },
          activity: activity_cells(sales),
          sales_overview: overview_rows(sales, units, line_value),
          stock_status: stock_status_counts,
          stock_by_category: stock_by('product_categories', 'product_category_id', 'Uncategorized'),
          stock_by_subcategory: stock_by('product_sub_categories', 'product_sub_category_id', 'Other')
        }
      end

      # Public: the strips render these server-side. previous is nil for All
      # time.
      def report_kpis
        @report_kpis ||= begin
          cur = totals_for(range.time_range)
          prev = range.previous && totals_for(range.previous.time_range)
          cur.merge(stock_on_hand: total_stock_quantity, previous: prev)
        end
      end

      private

      def sale_details
        @sale_details ||= Sale.where(kind: :Sale)
      end

      def sale_items
        @sale_items ||= SaleItem
          .joins(:sale)
          .where(sales: { kind: Sale.kinds[:Sale] })
          .merge(SaleItem.purchase_sale_types_sale_only)
          .where(kind: SaleItem.kinds[:Sale])
      end

      def totals_for(window)
        bills = sale_details.where(created_at: window)
        sales, count = bills.pick(Arel.sql('COALESCE(SUM(sales.total_bill), 0)'), Arel.sql('COUNT(*)'))
        units, line_value = sale_items.where(sales: { created_at: window })
                                      .pick(Arel.sql('COALESCE(SUM(sale_items.quantity), 0)'),
                                            Arel.sql('COALESCE(SUM(sale_items.total_sale_price), 0)'))
        {
          sales: sales.to_f,
          bills: count.to_i,
          units: units.to_f,
          product_sale_total: line_value.to_f,
          customers: bills.where.not(account_id: nil).distinct.count(:account_id)
        }
      end

      def comparison(current)
        previous = range.previous && range.fit(
          range.previous.series(sale_details, 'sales.created_at',
                                'COALESCE(SUM(sales.total_bill), 0)'),
          current.size
        )
        { categories: range.labels, current: current, previous: previous }
      end

      # Customers who bought in the range, split by whether their first sale
      # ever falls inside it (new) or before it (returning).
      def customers_new_vs_returning
        window = range.time_range
        ids = sale_details.where(created_at: window).where.not(account_id: nil).distinct.pluck(:account_id)
        unknown = sale_details.where(created_at: window, account_id: nil).count
        return { old_customers: 0, new_customers: 0, unknown_accounts: unknown } if ids.empty?

        firsts = sale_details.where(account_id: ids).group(:account_id).minimum(:created_at)
        new_c = firsts.count { |_id, t| t && t >= window.first }
        { old_customers: firsts.size - new_c, new_customers: new_c, unknown_accounts: unknown }
      end

      # Revenue per category / subcategory inside the range. table and fk are
      # fixed literals from #call, never request input.
      def sales_by(table, fk, fallback)
        title = Arel.sql("COALESCE(#{table}.title, '#{fallback}')")
        revenue = Arel.sql('COALESCE(SUM(sale_items.total_sale_price), 0)')
        sale_items
          .joins(:product)
          .joins("LEFT OUTER JOIN #{table} ON #{table}.id = products.#{fk}")
          .where(sales: { created_at: range.time_range })
          .where.not(product_id: nil)
          .group("#{table}.id", title)
          .order(Arel.sql("#{revenue} DESC"))
          .limit(TOP_LIMIT)
          .pluck(title, revenue)
          .map { |(name, amt)| { name: name.to_s, value: amt.to_f } }
      end

      # Stock held per category / subcategory — a snapshot, not dated.
      def stock_by(table, fk, fallback)
        title = Arel.sql("COALESCE(#{table}.title, '#{fallback}')")
        stock = Arel.sql('COALESCE(SUM(COALESCE(products.stock, 0)), 0)')
        Product
          .joins("LEFT OUTER JOIN #{table} ON #{table}.id = products.#{fk}")
          .group("#{table}.id", title)
          .order(Arel.sql("#{stock} DESC"))
          .limit(TOP_LIMIT)
          .pluck(title, stock)
          .map { |(name, qty)| { name: name.to_s, value: qty.to_f } }
      end

      def top_products_ranked
        sale_items
          .joins(:product)
          .where(sales: { created_at: range.time_range })
          .where.not(product_id: nil)
          .group('products.id', 'products.title')
          .order(Arel.sql('SUM(sale_items.total_sale_price) DESC'))
          .limit(TOP_LIMIT)
          .pluck(
            'products.title',
            Arel.sql('COALESCE(SUM(sale_items.total_sale_price), 0)'),
            Arel.sql('COALESCE(SUM(sale_items.quantity), 0)')
          )
          .map { |(name, amt, qty)| { name: name.to_s, value: amt.to_f, quantity: qty.to_f } }
      end

      # The best-selling product in each bucket of the range (Reports).
      def best_product_by_bucket
        hour = range.bucket == :hour
        period_sql = Arel.sql(hour ? 'HOUR(sales.created_at)' : 'DATE(sales.created_at)')
        rows = sale_items
          .joins(:product)
          .where(sales: { created_at: range.time_range })
          .where.not(product_id: nil)
          .group(period_sql, 'products.id', 'products.title')
          .pluck(period_sql, 'products.title',
                 Arel.sql('COALESCE(SUM(sale_items.quantity), 0)'),
                 Arel.sql('COALESCE(SUM(sale_items.total_sale_price), 0)'))

        # product totals per bucket index
        per_bucket = Hash.new { |h, k| h[k] = Hash.new { |hh, kk| hh[kk] = [0.0, 0.0] } }
        rows.each do |period, title, qty, amt|
          idx = bucket_index(period)
          next unless idx

          per_bucket[idx][title.to_s][0] += qty.to_f
          per_bucket[idx][title.to_s][1] += amt.to_f
        end

        range.buckets.each_with_index.map do |b, i|
          name, (qty, amt) = per_bucket[i].max_by { |_n, (_q, a)| a } || ['—', [0.0, 0.0]]
          { index: i + 1, label: b[:label], name: name, quantity: qty, value: amt }
        end
      end

      def bucket_index(period)
        if range.bucket == :hour
          range.buckets.index { |b| b[:key] == period.to_i }
        else
          d = period.is_a?(Date) ? period : Date.parse(period.to_s)
          range.buckets.index { |b| d >= b[:from].to_date && d <= b[:to].to_date }
        end
      end

      # Sales Activity heatmap. Up to two months it is a day-by-day calendar
      # (daily: true, each cell dated so the page can lay it out by weekday);
      # longer ranges get one cell per bucket instead.
      def activity_cells(sales)
        if range.days <= 62 && range.bucket != :hour
          by_day = sale_details.where(created_at: range.time_range)
                               .group(Arel.sql('DATE(sales.created_at)'))
                               .sum(:total_bill)
                               .transform_keys { |k| k.is_a?(Date) ? k : Date.parse(k.to_s) }
          {
            daily: true,
            cells: (range.from..range.to).map { |d| { date: d.iso8601, label: d.strftime('%a %-d %b'), value: by_day[d].to_f } }
          }
        else
          { daily: false, cells: range.labels.each_with_index.map { |l, i| { label: l, value: sales[i] } } }
        end
      end

      # Reports' overview table: one row per bucket of the range. total_stock
      # is stock received in the bucket (ProductStock rows), sold_stock the
      # units that went out.
      def overview_rows(sales, units, line_value)
        received = range.series(ProductStock.all, 'product_stocks.created_at', 'COALESCE(SUM(product_stocks.stock), 0)')
        range.buckets.each_with_index.map do |b, i|
          {
            index: i + 1,
            label: b[:label],
            amount: sales[i],
            qty: units[i],
            sold_stock: units[i],
            total_stock: received[i],
            total_sale_price: line_value[i]
          }
        end
      end

      def stock_status_counts
        stock_sql = 'COALESCE(products.stock, 0)'
        minimum_sql = 'COALESCE(products.minimum, 0)'
        {
          in_stock: Product.where("#{stock_sql} > 0").where("#{minimum_sql} <= #{stock_sql}").count,
          out_of_stock: Product.where("#{stock_sql} <= 0").count,
          low_stock: Product.where("#{stock_sql} > 0").where("#{minimum_sql} > #{stock_sql}").count
        }
      end

      def total_stock_quantity
        Product.sum(Arel.sql('COALESCE(products.stock, 0)')).to_f
      end
    end
  end
end
