# frozen_string_literal: true

module V2
  module Analytics
    # Single JSON payload for v2 CRM summary: stat tiles + charts + current calendar month.
    # Uses batched SQL (GROUP BY) instead of one query per day/month to keep the page fast.
    class CrmSummaryDashboardPayload
      def self.call(lead_scope:)
        new(lead_scope: lead_scope).call
      end

      def initialize(lead_scope:)
        @scope = lead_scope.unscope(:order)
      end

      def call
        year_month = chart_current_year_by_month
        {
          tiles: build_tiles,
          chart_today: chart_today_hourly,
          chart_week: chart_week_daily,
          chart_year_months: year_month,
          leads_trend: {
            day: leads_trend_current_month_days,
            month: { labels: year_month[:labels], data: year_month[:data] },
            year: leads_trend_last_five_years
          },
          assignees: assignee_lead_counts,
          calendar: calendar_bootstrap
        }
      end

      private

      def tz
        Time.zone
      end

      def leads_tbl
        Lead.quoted_table_name
      end

      def build_tiles
        total = @scope.count
        unassigned = @scope.where(assigned_to_id: nil).count
        # Subquery instead of pluck(all ids) — avoids loading huge id lists.
        sub = @scope.unscope(:order).reselect(:id)
        followups = FollowUp.where(followable_type: 'Lead', followable_id: sub).count
        {
          leads: total,
          followups: followups,
          unassigned: unassigned
        }
      end

      def calendar_bootstrap
        t = Time.zone.today
        CrmSummaryCalendarMonthPayload.call(
          lead_scope: @scope,
          request_params: { year: t.year, month: t.month }
        )
      end

      def chart_today_hourly
        hours = (0..23).to_a
        day = tz.today
        range = day.in_time_zone(tz).all_day
        rel = @scope.where(created_at: range)
        raw = rel.unscope(:order).group(Arel.sql("HOUR(#{leads_tbl}.created_at)")).count
        by_hour = raw.transform_keys { |k| k.to_i }
        data = hours.map { |h| (by_hour[h] || 0).to_i }
        {
          labels: hours.map { |h| format('%02d:00', h) },
          data: data
        }
      end

      def chart_week_daily
        start_d = tz.today.beginning_of_week(:monday)
        start_t = start_d.in_time_zone(tz).beginning_of_day
        end_t = (start_d + 6).in_time_zone(tz).end_of_day
        rel = @scope.where(created_at: start_t..end_t)
        raw = rel.unscope(:order).group(Arel.sql("DATE(#{leads_tbl}.created_at)")).count
        by_date = raw.transform_keys { |k| (k.is_a?(Date) ? k : Date.parse(k.to_s)) }
        data = (0..6).map { |i| (by_date[start_d + i] || 0).to_i }
        { labels: %w[Mon Tue Wed Thu Fri Sat Sun], data: data }
      end

      def chart_current_year_by_month
        y = tz.today.year
        start_t = Date.new(y, 1, 1).in_time_zone(tz).beginning_of_day
        end_t = Date.new(y, 12, 31).in_time_zone(tz).end_of_day
        rel = @scope.where(created_at: start_t..end_t)
        raw = rel.unscope(:order).group(Arel.sql("MONTH(#{leads_tbl}.created_at)")).count
        by_m = raw.transform_keys { |k| k.to_i }
        data = (1..12).map { |m| (by_m[m] || 0).to_i }
        { labels: %w[Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec], data: data }
      end

      def leads_trend_current_month_days
        today = tz.today
        start_t = today.beginning_of_month.in_time_zone(tz).beginning_of_day
        end_t = today.end_of_month.in_time_zone(tz).end_of_day
        rel = @scope.where(created_at: start_t..end_t)
        raw = rel.unscope(:order).group(Arel.sql("DAY(#{leads_tbl}.created_at)")).count
        by_dom = raw.transform_keys { |k| k.to_i }
        end_d = today.end_of_month
        data = (1..end_d.day).map { |dom| (by_dom[dom] || 0).to_i }
        labels = (1..end_d.day).map(&:to_s)
        { labels: labels, data: data }
      end

      def leads_trend_last_five_years
        y = tz.today.year
        years = ((y - 4)..y).to_a
        start_t = Date.new(y - 4, 1, 1).in_time_zone(tz).beginning_of_year.beginning_of_day
        end_t = Date.new(y, 12, 31).in_time_zone(tz).end_of_year.end_of_day
        rel = @scope.where(created_at: start_t..end_t)
        raw = rel.unscope(:order).group(Arel.sql("YEAR(#{leads_tbl}.created_at)")).count
        by_y = raw.transform_keys { |k| k.to_i }
        data = years.map { |yy| (by_y[yy] || 0).to_i }
        { labels: years.map(&:to_s), data: data }
      end

      def assignee_lead_counts
        return { categories: [], data: [] } unless @scope.exists?

        h = @scope.where.not(assigned_to_id: nil).group(:assigned_to_id).count
        return { categories: [], data: [] } if h.empty?

        pairs = h.sort_by { |_, c| -c }.first(15)
        user_ids = pairs.map(&:first)
        names = User.where(id: user_ids).pluck(:id, :name).to_h
        {
          categories: pairs.map { |id, _| names[id].presence || "User #{id}" },
          data: pairs.map { |_, c| c }
        }
      end
    end
  end
end
