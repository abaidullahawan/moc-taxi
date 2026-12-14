# frozen_string_literal: true

module V2
  module Analytics
    # JSON for the v2 purchase summary.
    #
    # Every panel reports for ONE date range — the page's hero picker, a
    # SummaryRange built from ?range= (or from/to). The strip, Performance,
    # the category splits, Stock Intake, Most Purchased and the Overview all
    # cover the same window; the strip and Performance compare it with the
    # period just before it. There are no per-panel period tabs.
    class PurchaseDashboardPayload
      TOP_LIMIT = 10

      def self.call(request_params: {})
        new(request_params: request_params).call
      end

      def initialize(request_params: {})
        @params = request_params
      end

      def range
        @range ||= SummaryRange.from_params(@params, earliest: -> { purchase_details.minimum(:created_at) })
      end

      def call
        value = range.series(purchase_details, 'purchases.created_at',
                             'COALESCE(SUM(purchases.total_bill), 0)')
        {
          range: range.to_h,
          # Performance: purchase value per bucket against the period before.
          comparison: comparison(value),
          purchases_by_category: spend_by('product_categories', 'product_category_id', 'Uncategorized'),
          purchases_by_subcategory: spend_by('product_sub_categories', 'product_sub_category_id', 'Other'),
          # Stock Intake: units received per bucket.
          intake: {
            categories: range.labels,
            data: range.series(purchase_line_items, 'purchases.created_at',
                               'COALESCE(SUM(purchase_items.quantity), 0)')
          },
          top_products: top_products,
          # Overview: purchase value as a running total across the range, so
          # the panel shows how the period built up rather than repeating
          # Performance's per-bucket line.
          purchase_overview: { categories: range.labels, data: running(value) }
        }
      end

      # Public: the strip renders these server-side, with the previous
      # period's figures for the deltas.
      def summary_cards
        @summary_cards ||= begin
          cur = totals_for(range.time_range)
          prev = range.previous && totals_for(range.previous.time_range)
          cur.merge(previous: prev)
        end
      end

      private

      def purchase_details
        @purchase_details ||= Purchase.where(kind: :Purchase)
      end

      def purchase_line_items
        PurchaseItem
          .joins(:purchase)
          .where(purchases: { kind: Purchase.kinds[:Purchase] })
          .where(kind: PurchaseItem.kinds[:Purchase])
          .merge(PurchaseItem.purchase_sale_types_sale_only)
      end

      def totals_for(window)
        bills = purchase_details.where(created_at: window)
        amount, count = bills.pick(Arel.sql('COALESCE(SUM(purchases.total_bill), 0)'), Arel.sql('COUNT(*)'))
        {
          amount: amount.to_f,
          bills: count.to_i,
          units: purchase_line_items.where(purchases: { created_at: window }).sum(:quantity).to_f,
          suppliers: bills.where.not(sys_user_id: nil).distinct.count(:sys_user_id)
        }
      end

      def comparison(current)
        previous = range.previous && range.fit(
          range.previous.series(purchase_details, 'purchases.created_at',
                                'COALESCE(SUM(purchases.total_bill), 0)'),
          current.size
        )
        { categories: range.labels, current: current, previous: previous }
      end

      def running(values)
        total = 0.0
        values.map { |v| total += v.to_f }
      end

      # Spend per category / subcategory inside the range. table and fk are
      # fixed literals from #call, never request input.
      def spend_by(table, fk, fallback)
        title = Arel.sql("COALESCE(#{table}.title, '#{fallback}')")
        spend = Arel.sql('COALESCE(SUM(purchase_items.total_cost_price), 0)')
        purchase_line_items
          .joins(:product)
          .joins("LEFT OUTER JOIN #{table} ON #{table}.id = products.#{fk}")
          .where(purchases: { created_at: range.time_range })
          .where.not(product_id: nil)
          .group("#{table}.id", title)
          .order(Arel.sql("#{spend} DESC"))
          .limit(TOP_LIMIT)
          .pluck(title, spend)
          .map { |(name, amt)| { name: name.to_s, value: amt.to_f } }
      end

      def top_products
        purchase_line_items
          .joins(:product)
          .where(purchases: { created_at: range.time_range })
          .where.not(product_id: nil)
          .group('products.id', 'products.title')
          .order(Arel.sql('COALESCE(SUM(purchase_items.total_cost_price), 0) DESC'))
          .limit(TOP_LIMIT)
          .pluck(
            'products.title',
            Arel.sql('COALESCE(SUM(purchase_items.total_cost_price), 0)'),
            Arel.sql('COALESCE(SUM(purchase_items.quantity), 0)')
          )
          .map { |(name, amt, qty)| { name: name.to_s, value: amt.to_f, quantity: qty.to_f } }
      end
    end
  end
end
