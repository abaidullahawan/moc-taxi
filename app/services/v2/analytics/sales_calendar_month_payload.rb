# frozen_string_literal: true

module V2
  module Analytics
    # Per-day stock, sale amount, cost, and sold units for the sales/product calendar.
    class SalesCalendarMonthPayload
      def self.call(request_params:)
        new(request_params: request_params).call
      end

      def initialize(request_params:)
        raw = request_params.respond_to?(:to_unsafe_h) ? request_params.to_unsafe_h : request_params.to_h
        @p = raw.with_indifferent_access
      end

      def call
        y = @p[:calendar_year].presence&.to_i || Time.zone.now.year
        m = @p[:calendar_month].presence&.to_i || Time.zone.now.month
        unless Date.valid_date?(y, m, 1)
          y = Time.zone.now.year
          m = Time.zone.now.month
        end

        {
          meta: { calendar_year: y, calendar_month: m },
          calendar: build_calendar(y, m)
        }
      end

      private

      def build_calendar(year, month)
        start_date = Date.new(year, month, 1)
        end_date = start_date.end_of_month
        range = start_date.beginning_of_day..end_date.end_of_day

        sale_scope = base_sale_scope.where(created_at: range)
        sale_h = daily_sum_by_date(sale_scope, 'sales', :total_bill)

        units_h = daily_units_sold(range)
        cost_h = daily_cost(range)
        stock_h = daily_stock_quantity(range)
        today_stock = today_live_stock_total if end_date >= Time.zone.today

        cal = {}
        (start_date..end_date).each do |d|
          key = d.strftime('%Y-%m-%d')
          stock_val = (stock_h[key] || 0.0).to_f
          stock_val = today_stock if d == Time.zone.today && stock_val.zero? && today_stock.positive?
          cal[key] = {
            stock: stock_val,
            sale: (sale_h[key] || 0.0).to_f,
            sold_units: (units_h[key] || 0.0).to_f,
            cost: (cost_h[key] || 0.0).to_f
          }
        end
        cal
      end

      def base_sale_scope
        Sale.where(kind: :Sale)
      end

      def daily_sum_by_date(relation, table, sum_column)
        date_sql = Arel.sql("DATE(#{table}.created_at)")
        sum_sql = Arel.sql("COALESCE(SUM(#{table}.#{sum_column}), 0)")
        relation
          .group(date_sql)
          .pluck(date_sql, sum_sql)
          .to_h
          .transform_keys { |d| date_key(d) }
          .transform_values(&:to_f)
      end

      def daily_stock_quantity(range)
        date_sql = Arel.sql('DATE(product_stocks.created_at)')
        sum_sql = Arel.sql('COALESCE(SUM(product_stocks.stock), 0)')
        ProductStock
          .where(created_at: range)
          .group(date_sql)
          .pluck(date_sql, sum_sql)
          .to_h
          .transform_keys { |d| date_key(d) }
          .transform_values { |v| v.to_f }
      end

      def today_live_stock_total
        Product.sum(Arel.sql('COALESCE(products.stock, 0)')).to_f
      end

      def daily_cost(range)
        date_sql = Arel.sql('DATE(sales.created_at)')
        sum_sql = Arel.sql('COALESCE(SUM(sale_items.total_cost_price), 0)')
        SaleItem
          .joins(:sale)
          .where(sales: { kind: Sale.kinds[:Sale] })
          .where(sales: { created_at: range })
          .merge(SaleItem.purchase_sale_types_sale_only)
          .where(kind: SaleItem.kinds[:Sale])
          .group(date_sql)
          .pluck(date_sql, sum_sql)
          .to_h
          .transform_keys { |d| date_key(d) }
          .transform_values { |v| v.to_f }
      end

      def daily_units_sold(range)
        date_sql = Arel.sql('DATE(sales.created_at)')
        sum_sql = Arel.sql('COALESCE(SUM(sale_items.quantity), 0)')
        SaleItem
          .joins(:sale)
          .where(sales: { kind: Sale.kinds[:Sale] })
          .where(sales: { created_at: range })
          .merge(SaleItem.purchase_sale_types_sale_only)
          .where(kind: SaleItem.kinds[:Sale])
          .group(date_sql)
          .pluck(date_sql, sum_sql)
          .to_h
          .transform_keys { |d| date_key(d) }
          .transform_values { |v| v.to_f }
      end

      def date_key(d)
        return d.strftime('%Y-%m-%d') if d.is_a?(Date)
        return d.to_date.strftime('%Y-%m-%d') if d.respond_to?(:to_date)

        Date.parse(d.to_s).strftime('%Y-%m-%d')
      end
    end
  end
end
