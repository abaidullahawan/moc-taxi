# frozen_string_literal: true

module V2
  module Analytics
    # Leads-only comparison for v2 CRM summary (ApexCharts).
    # Day: hourly (00–23) new leads for yesterday vs today (created_at in scope).
    # Month: leads created per calendar day last month vs current month.
    # Year: leads created per calendar month last year vs current year.
    class CrmSummaryComparisonPayload
      def self.call(lead_scope:, request_params:)
        new(lead_scope: lead_scope, request_params: request_params).call
      end

      def initialize(lead_scope:, request_params:)
        @lead_scope = lead_scope
        @p = normalize_params(request_params)
      end

      def call
        return empty_for_period unless lead_scope_exists?

        case period
        when 'day'
          build_day
        when 'year'
          build_year
        else
          build_month
        end
      end

      private

      def lead_scope_exists?
        @lead_scope.unscope(:order).exists?
      end

      def leads_table
        Lead.quoted_table_name
      end

      def normalize_params(request_params)
        raw = if request_params.respond_to?(:to_unsafe_h)
                request_params.to_unsafe_h
              else
                request_params.to_h
              end
        raw.with_indifferent_access
      end

      def period
        p = @p[:period].to_s.downcase
        return p if %w[day month year].include?(p)

        'month'
      end

      def empty_for_period
        case period
        when 'day'
          {
            period: 'day',
            day_mode: 'hourly',
            labels: (0..23).map { |h| format('%02d:00', h) },
            series: [
              { name: 'Yesterday', data: Array.new(24, 0) },
              { name: 'Today', data: Array.new(24, 0) }
            ]
          }
        when 'year'
          {
            period: 'year',
            labels: year_month_labels,
            series: [
              { name: 'Last year (leads)', data: Array.new(12, 0) },
              { name: 'Current year (leads)', data: Array.new(12, 0) }
            ]
          }
        else
          {
            period: 'month',
            labels: (1..31).map(&:to_s),
            series: [
              { name: 'Last month (leads)', data: Array.new(31, 0) },
              { name: 'Current month (leads)', data: Array.new(31, 0) }
            ]
          }
        end
      end

      def tz
        Time.zone
      end

      def build_day
        yday = (tz.today - 1)
        tday = tz.today
        {
          period: 'day',
          day_mode: 'hourly',
          labels: (0..23).map { |h| format('%02d:00', h) },
          series: [
            { name: 'Yesterday', data: hourly_lead_counts_for_calendar_day(yday) },
            { name: 'Today', data: hourly_lead_counts_for_calendar_day(tday) }
          ],
          meta: {
            yesterday_on: yday.iso8601,
            today_on: tday.iso8601
          }
        }
      end

      def hourly_lead_counts_for_calendar_day(date)
        range = date.in_time_zone(tz).all_day
        rel = @lead_scope.unscope(:order).where(created_at: range)
        raw = rel.group(Arel.sql("HOUR(#{leads_table}.created_at)")).count
        by_h = raw.transform_keys { |k| k.to_i }
        (0..23).map { |h| (by_h[h] || 0).to_i }
      end

      def build_month
        today = tz.today
        prev_month_start = (today - 1.month).beginning_of_month
        cur_my = [today.year, today.month]
        prev_my = [prev_month_start.year, prev_month_start.month]
        p_start = Date.new(prev_my[0], prev_my[1], 1)
        p_end = p_start.end_of_month
        c_start = today.beginning_of_month
        c_end = today.end_of_month
        p_range = p_start.in_time_zone(tz).beginning_of_day..p_end.in_time_zone(tz).end_of_day
        c_range = c_start.in_time_zone(tz).beginning_of_day..c_end.in_time_zone(tz).end_of_day

        last_h = leads_count_by_day_of_month(p_range)
        cur_h  = leads_count_by_day_of_month(c_range)

        labels = (1..31).map(&:to_s)
        last_data = (1..31).map { |dom| value_or_nil_for_day(dom, prev_my, last_h) }
        cur_data  = (1..31).map { |dom| value_or_nil_for_day(dom, cur_my, cur_h) }

        {
          period: 'month',
          labels: labels,
          series: [
            { name: 'Last month (leads)', data: last_data },
            { name: 'Current month (leads)', data: cur_data }
          ],
          meta: {
            last_month: '%04d-%02d' % [prev_month_start.year, prev_month_start.month],
            current_month: '%04d-%02d' % [today.year, today.month]
          }
        }
      end

      def leads_count_by_day_of_month(time_range)
        raw = @lead_scope.unscope(:order)
          .where(created_at: time_range)
          .group(Arel.sql("DAY(#{leads_table}.created_at)"))
          .count
        raw.transform_keys { |k| k.to_i }
      end

      def value_or_nil_for_day(dom, ymonth, hash)
        d = date_if_valid(ymonth[0], ymonth[1], dom)
        return nil unless d

        (hash[dom] || 0)
      end

      def build_year
        this_year = tz.today.year
        last_y = this_year - 1
        {
          period: 'year',
          labels: year_month_labels,
          series: [
            { name: "Last year (#{last_y}, leads)", data: leads_totals_by_month(last_y) },
            { name: "Current year (#{this_year}, leads)", data: leads_totals_by_month(this_year) }
          ],
          meta: {
            last_year: last_y,
            current_year: this_year
          }
        }
      end

      def year_month_labels
        %w[Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec]
      end

      def year_full_range(y)
        t = Date.new(y, 1, 1).in_time_zone(tz)
        t.beginning_of_year..t.end_of_year
      end

      def leads_totals_by_month(year)
        r = year_full_range(year)
        raw = @lead_scope.unscope(:order)
          .where(created_at: r)
          .group(Arel.sql("MONTH(#{leads_table}.created_at)"))
          .count
        h = raw.transform_keys { |k| k.to_i }
        (1..12).map { |m| (h[m] || 0).to_i }
      end

      def date_if_valid(y, m, d)
        Date.new(y, m, d)
      rescue ArgumentError
        nil
      end
    end
  end
end
