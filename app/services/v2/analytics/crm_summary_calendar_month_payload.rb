# frozen_string_literal: true

module V2
  module Analytics
    # Per-day follow-up and note counts for a calendar month, scoped to V2 leads the user can see.
    # Follow-ups: bucket by follow_ups.date; notes: by notes.created_at.
    # Uses subqueries and SQL GROUP BY (no pluck-of-all-ids) so large lead sets stay fast.
    class CrmSummaryCalendarMonthPayload
      def self.call(lead_scope:, request_params:)
        new(lead_scope: lead_scope, request_params: request_params).call
      end

      def initialize(lead_scope:, request_params:)
        @lead_scope = lead_scope
        @p = normalize_params(request_params)
      end

      def call
        calendar_year, calendar_month = coalesce_ym
        start_date = Date.new(calendar_year, calendar_month, 1)
        end_date = start_date.end_of_month
        tz = Time.zone
        range = start_date.in_time_zone(tz).beginning_of_day..end_date.in_time_zone(tz).end_of_day
        return empty_payload(calendar_year, calendar_month, start_date, end_date) unless lead_scope_exists?

        fu_by_key = count_follow_ups_by_day_sql(range, tz)
        notes_by_key = count_notes_by_day_sql(range, tz)
        leads_by_key = count_leads_created_by_day_sql(range)

        cal = {}
        (start_date..end_date).each do |d|
          key = d.strftime('%Y-%m-%d')
          cal[key] = {
            followups_count: fu_by_key[key] || 0,
            notes_count: notes_by_key[key] || 0,
            leads_count: leads_by_key[key] || 0
          }
        end

        {
          meta: {
            calendar_year: calendar_year,
            calendar_month: calendar_month
          },
          calendar: cal
        }
      end

      private

      def lead_id_subquery
        @lead_scope.unscope(:order).reselect(:id)
      end

      def lead_scope_exists?
        @lead_scope.unscope(:order).exists?
      end

      def normalize_params(request_params)
        raw = if request_params.respond_to?(:to_unsafe_h)
                request_params.to_unsafe_h
              else
                request_params.to_h
              end
        raw.with_indifferent_access
      end

      def coalesce_ym
        year = @p[:year].presence&.to_i || @p[:calendar_year].presence&.to_i || Time.current.year
        month = @p[:month].presence&.to_i || @p[:calendar_month].presence&.to_i || Time.current.month
        unless Date.valid_date?(year, month, 1)
          year = Time.current.year
          month = Time.current.month
        end
        [year, month]
      end

      def fu_table
        FollowUp.quoted_table_name
      end

      def notes_table
        Note.quoted_table_name
      end

      def count_follow_ups_by_day_sql(range, _tz)
        raw = FollowUp.where(followable_type: 'Lead', followable_id: lead_id_subquery)
          .where.not(date: nil)
          .where(date: range)
          .unscope(:order)
          .group(Arel.sql("DATE(#{fu_table}.date)"))
          .count
        normalize_group_keys(raw)
      end

      def count_notes_by_day_sql(range, _tz)
        raw = Note.where(notable_type: 'Lead', notable_id: lead_id_subquery)
          .where(created_at: range)
          .unscope(:order)
          .group(Arel.sql("DATE(#{notes_table}.created_at)"))
          .count
        normalize_group_keys(raw)
      end

      def count_leads_created_by_day_sql(range)
        raw = @lead_scope.unscope(:order)
          .where(created_at: range)
          .group(Arel.sql("DATE(#{leads_table}.created_at)"))
          .count
        normalize_group_keys(raw)
      end

      def leads_table
        Lead.quoted_table_name
      end

      def normalize_group_keys(raw)
        h = {}
        raw.each do |k, v|
          key = date_key_str(k)
          h[key] = v if key
        end
        h
      end

      def date_key_str(k)
        case k
        when Date
          k.strftime('%Y-%m-%d')
        when Time, ActiveSupport::TimeWithZone
          k.in_time_zone(Time.zone).to_date.strftime('%Y-%m-%d')
        else
          begin
            Date.parse(k.to_s).strftime('%Y-%m-%d')
          rescue ArgumentError
            nil
          end
        end
      end

      def empty_payload(year, month, start_date, end_date)
        cal = {}
        (start_date..end_date).each do |d|
          key = d.strftime('%Y-%m-%d')
          cal[key] = { followups_count: 0, notes_count: 0, leads_count: 0 }
        end
        {
          meta: { calendar_year: year, calendar_month: month },
          calendar: cal
        }
      end
    end
  end
end
