# frozen_string_literal: true

module V2
  module Analytics
    class ContractCalendarPayload
      def self.call(relation:, request_params:)
        new(relation: relation, request_params: request_params).call
      end

      def initialize(relation:, request_params:)
        @relation = relation
        @p = normalize_params(request_params)
      end

      def call
        calendar_year, calendar_month = coalesce_calendar_dates
        {
          meta: {
            calendar_year: calendar_year,
            calendar_month: calendar_month
          },
          calendar: calendar_month_hash(calendar_year, calendar_month)
        }
      end

      private

      def normalize_params(request_params)
        raw = request_params.respond_to?(:to_unsafe_h) ? request_params.to_unsafe_h : request_params.to_h
        raw.with_indifferent_access
      end

      def coalesce_calendar_dates
        calendar_year = @p[:calendar_year].presence&.to_i || Time.current.year
        calendar_month = @p[:calendar_month].presence&.to_i || Time.current.month
        unless Date.valid_date?(calendar_year, calendar_month, 1)
          calendar_year = Time.current.year
          calendar_month = Time.current.month
        end
        [calendar_year, calendar_month]
      end

      def calendar_month_hash(year, month)
        start_date = Date.new(year, month, 1)
        end_date = start_date.end_of_month
        rows = @relation.pluck(:effective_on, :expires_on)

        cal = {}
        (start_date..end_date).each do |d|
          key = d.strftime('%Y-%m-%d')
          cal[key] = counts_for_day(rows, d)
        end
        cal
      end

      def counts_for_day(rows, d)
        past = 0
        present = 0
        future = 0

        rows.each do |effective_on, expires_on|
          if effective_on.present? && effective_on > d
            future += 1
          elsif expires_on.present? && expires_on < d
            past += 1
          else
            present += 1
          end
        end

        { past: past, present: present, future: future }
      end
    end
  end
end
