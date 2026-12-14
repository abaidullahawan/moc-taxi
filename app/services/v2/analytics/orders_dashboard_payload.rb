# frozen_string_literal: true

module V2
  module Analytics
    # JSON for the v2 Sales Summary "Orders" tab.
    #
    # This service exists because the Orders tab previously read six keys —
    # orders_by_category, orders_by_subcategory, today_orders,
    # today_orders_hourly, orders_comparison, orders_recovery — that NOTHING in
    # the app produced. The panels fell back to the sales payload, so the tab
    # rendered SALES figures under ORDER labels: a correctness bug, not a
    # cosmetic one, on a screen an operator uses to reconcile the two.
    #
    # Orders are the commitment (Order + OrderItem); sales are the fulfilment
    # (PurchaseSaleDetail). They are deliberately different numbers, and the
    # whole point of the tab is being able to compare them.
    #
    # Mirrors SalesDashboardPayload's shape so the same client renderer can
    # paint either view without branching on which one it is.
    class OrdersDashboardPayload
      # Every panel reports for the Sales page's one date range (?range= or
      # from/to, a SummaryRange) — the same window as the Sales view beside it,
      # so the two can be compared like for like.
      def self.call(request_params: {}, transaction_type: 'Purchase')
        new(request_params: request_params, transaction_type: transaction_type).call
      end

      def initialize(request_params: {}, transaction_type: 'Purchase')
        @params = request_params
        @transaction_type = transaction_type
      end

      def range
        @range ||= SummaryRange.from_params(@params, earliest: -> { orders.minimum(:created_at) })
      end

      def call
        value = range.series(orders, "#{ot}.created_at", "COALESCE(SUM(#{ot}.total_bill), 0)")
        units = range.series(order_items, "#{ot}.created_at", "COALESCE(SUM(#{lt}.quantity), 0)")
        {
          range: range.to_h,
          report: report_kpis,
          comparison: {
            categories: range.labels,
            current: value,
            previous: range.previous && range.fit(
              range.previous.series(orders, "#{ot}.created_at", "COALESCE(SUM(#{ot}.total_bill), 0)"), value.size
            )
          },
          orders_by_category: by_category,
          orders_by_subcategory: by_subcategory,
          orders_by_status: by_status,
          top_products: top_products,
          # Reports' overview table: one row per bucket of the range.
          orders_overview: range.buckets.each_with_index.map do |b, i|
            { index: i + 1, label: b[:label], qty: units[i], amount: value[i] }
          end
        }
      end

      private

      attr_reader :transaction_type

      # The side's tables since the order split: sale orders for Sale, purchase
      # orders for Purchase (OrderQuery).
      def order_model
        @order_model ||= OrderQuery.model_for(transaction_type)
      end

      def ot
        order_model.table_name
      end

      def lt
        order_model.reflect_on_association(:order_items).klass.table_name
      end

      def orders
        @orders ||= order_model.where(transaction_type: transaction_type)
      end

      def order_items
        line_model = order_model.reflect_on_association(:order_items).klass
        header = line_model.reflect_on_all_associations(:belongs_to).find { |assoc| assoc.klass == order_model }.name
        line_model.joins(header).where(ot => { transaction_type: order_model.transaction_types.fetch(transaction_type) })
      end

      def window
        range.time_range
      end

      # Category / subcategory come off the product behind each line, which is
      # why these join through order_items rather than reading the order.
      def by_category
        grouped_items('product_categories.title', :product_category)
      end

      def by_subcategory
        grouped_items('product_sub_categories.title', :product_sub_category)
      end

      def grouped_items(column, association)
        order_items
          .where(ot => { created_at: window })
          .joins(product: association)
          .group(column)
          .sum(:total_sale_price)
          .map { |name, value| { name: name.presence || 'Other', value: value.to_f } }
          .sort_by { |r| -r[:value] }
      end

      # Status of the orders placed in the range: how much of it is committed
      # but not yet cleared.
      def by_status
        orders.where(created_at: window).group(:status).sum(:total_bill)
              .map { |name, value| { name: name.presence || 'Unspecified', value: value.to_f } }
              .sort_by { |r| -r[:value] }
      end

      def top_products
        order_items
          .where(ot => { created_at: window })
          .joins(:product)
          .group('products.title')
          .pluck(Arel.sql('products.title'),
                 Arel.sql("COALESCE(SUM(#{lt}.total_sale_price), 0)"),
                 Arel.sql("COALESCE(SUM(#{lt}.quantity), 0)"))
          .map { |name, value, qty| { name: name, value: value.to_f, quantity: qty.to_f } }
          .sort_by { |r| -r[:value] }
          .first(10)
      end

      def totals_for(w)
        scope = orders.where(created_at: w)
        {
          value: scope.sum(:total_bill).to_f,
          count: scope.count,
          units: order_items.where(ot => { created_at: w }).sum(:quantity).to_f
        }
      end

      # Range figures with the previous period's for the deltas. Open orders
      # is a standing figure — what is outstanding now — not a dated one.
      def report_kpis
        totals_for(window).merge(
          previous: range.previous && totals_for(range.previous.time_range),
          open_orders_value: orders.where(status: %w[Order Pending UnClear]).sum(:total_bill).to_f
        )
      end
    end
  end
end
