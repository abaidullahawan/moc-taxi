# frozen_string_literal: true

module V2
  module Analytics
    # Builds JSON: meta, charts (days/months/years), calendar — or calendar_only: meta + calendar.
    # Charts respect +date_from+ / +date_to+ (YYYY-MM-DD). calendar_only still uses calendar_year/calendar_month.
    class CreditDebitPayload
      def self.call(relation:, opening_balance:, request_params:)
        new(relation: relation, opening_balance: opening_balance, request_params: request_params).call
      end

      def initialize(relation:, opening_balance:, request_params:)
        @relation = relation
        @opening_balance = opening_balance.to_f
        @p = normalize_params(request_params)
      end

      def call
        if calendar_only_request?
          calendar_year, calendar_month = coalesce_calendar_dates
          return calendar_only_payload(calendar_year, calendar_month)
        end

        from_d, to_d = analytics_date_range
        calendar_year, calendar_month = coalesce_calendar_dates_for_full(from_d, to_d)

        min_created = @relation.minimum(:created_at)&.to_date
        max_date = Date.current

        {
          meta: {
            date_from: from_d.strftime('%Y-%m-%d'),
            date_to: to_d.strftime('%Y-%m-%d'),
            calendar_year: calendar_year,
            calendar_month: calendar_month,
            min_date: min_created&.strftime('%Y-%m-%d'),
            max_date: max_date.strftime('%Y-%m-%d')
          },
          charts: {
            days: chart_days_for_range(from_d, to_d),
            months: chart_months_for_range(from_d, to_d),
            years: chart_years_for_range(from_d, to_d)
          },
          calendar: calendar_month_hash(calendar_year, calendar_month)
        }
      end

      private

      def calendar_only_payload(calendar_year, calendar_month)
        {
          meta: {
            calendar_year: calendar_year,
            calendar_month: calendar_month
          },
          calendar: calendar_month_hash(calendar_year, calendar_month)
        }
      end

      def normalize_params(request_params)
        raw = request_params.respond_to?(:to_unsafe_h) ? request_params.to_unsafe_h : request_params.to_h
        raw.with_indifferent_access
      end

      def calendar_only_request?
        v = @p[:calendar_only]
        return true if v == true || v == 1
        return false if v.blank?

        %w[1 true t yes on].include?(v.to_s.downcase)
      end

      def parse_date_param(value)
        return nil if value.blank?

        Date.parse(value.to_s)
      rescue ArgumentError, TypeError
        nil
      end

      def analytics_date_range
        to_d = parse_date_param(@p[:date_to]) || Date.current
        from_d = parse_date_param(@p[:date_from]) || to_d.beginning_of_month
        from_d, to_d = to_d, from_d if from_d > to_d
        [from_d, to_d]
      end

      # Calendar month for embedded widget: explicit params, or month of range end, or today.
      def coalesce_calendar_dates_for_full(from_d, to_d)
        y = @p[:calendar_year].presence&.to_i
        m = @p[:calendar_month].presence&.to_i
        if y.present? && m.present? && Date.valid_date?(y, m, 1)
          return [y, m]
        end

        [to_d.year, to_d.month]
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

      def chart_years_for_range(from_d, to_d)
        labels = []
        debit = []
        credit = []

        y = from_d.year
        while y <= to_d.year
          year_start = Date.new(y, 1, 1)
          year_end = Date.new(y, 12, 31)
          seg_start = [year_start, from_d].max.beginning_of_day
          seg_end = [year_end, to_d].min.end_of_day
          range = seg_start..seg_end
          labels << y.to_s
          debit << @relation.where(created_at: range).sum(:debit).to_f
          credit << @relation.where(created_at: range).sum(:credit).to_f
          y += 1
        end

        { labels: labels, debit: debit, credit: credit }
      end

      def chart_months_for_range(from_d, to_d)
        labels = []
        debit = []
        credit = []

        d = from_d.beginning_of_month
        while d <= to_d
          month_start = [d, from_d].max.beginning_of_day
          month_end = [d.end_of_month, to_d].min.end_of_day
          range = month_start..month_end
          labels << d.strftime('%b %Y')
          debit << @relation.where(created_at: range).sum(:debit).to_f
          credit << @relation.where(created_at: range).sum(:credit).to_f
          d = d.next_month
        end

        { labels: labels, debit: debit, credit: credit }
      end

      def chart_days_for_range(from_d, to_d)
        labels = []
        debit = []
        credit = []

        (from_d..to_d).each do |d|
          labels << "#{d.day} #{d.strftime('%b')}"
          range = d.beginning_of_day..d.end_of_day
          debit << @relation.where(created_at: range).sum(:debit).to_f
          credit << @relation.where(created_at: range).sum(:credit).to_f
        end

        { labels: labels, debit: debit, credit: credit, mode: 'range' }
      end

      def calendar_month_hash(year, month)
        start_date = Date.new(year, month, 1)
        end_date = start_date.end_of_month
        range = start_date.beginning_of_day..end_date.end_of_day

        sums_rows = @relation
          .where(created_at: range)
          .group(Arel.sql('DATE(created_at)'))
          .pluck(
            Arel.sql('DATE(created_at)'),
            Arel.sql('COALESCE(SUM(debit), 0)'),
            Arel.sql('COALESCE(SUM(credit), 0)')
          )

        sums_by_key = {}
        sums_rows.each do |d, deb, cred|
          key = calendar_sql_date_key(d)
          sums_by_key[key] = { debit: deb.to_f, credit: cred.to_f }
        end

        cal = {}

        (start_date..end_date).each do |d|
          key = d.strftime('%Y-%m-%d')
          pair = sums_by_key[key] || { debit: 0.0, credit: 0.0 }
          net_to_date = @relation
            .where('created_at <= ?', d.end_of_day)
            .sum(Arel.sql('COALESCE(credit, 0) - COALESCE(debit, 0)'))
            .to_f
          closing = @opening_balance + net_to_date

          cal[key] = {
            debit: pair[:debit],
            credit: pair[:credit],
            balance: closing
          }
        end

        cal
      end

      def calendar_sql_date_key(d)
        return d.strftime('%Y-%m-%d') if d.is_a?(Date)
        return d.to_date.strftime('%Y-%m-%d') if d.respond_to?(:to_date)

        Date.parse(d.to_s).strftime('%Y-%m-%d')
      end
    end
  end
end
