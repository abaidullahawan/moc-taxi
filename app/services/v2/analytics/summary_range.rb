# frozen_string_literal: true

module V2
  module Analytics
    # The one date range a summary page is filtered by.
    #
    # Every summary (Sales, Purchase, Products, Expense, Expense vouchers,
    # Accounts, Staff, Users, Contracts) has a single range picker in its hero,
    # and every card and panel on the page reports for that range — totals for
    # it, a comparison against the period just before it, and charts bucketed
    # to suit its length. This object is the whole of that contract, so the
    # pages cannot each invent their own idea of "this month".
    #
    #   range = SummaryRange.from_params(params)
    #   range.time_range        # Time..Time, for where(created_at: …)
    #   range.previous          # the comparison window, or nil for All time
    #   range.buckets           # [{ key:, label:, from:, to: }] for a chart
    #   range.bucketize(by_day) # a { Date => value } hash folded into buckets
    #
    # A server-side filter (see filters-belong-in-the-backend): the key is
    # whitelisted, custom dates are parsed, clamped and ordered, and anything
    # unrecognised falls back to the default rather than reaching a query.
    #
    # Periods are trimmed at today. "This month" on the 1st is the 1st only,
    # so a chart never draws a flat line across days that have not happened,
    # and its comparison is the same number of days at the start of last month.
    class SummaryRange
      PRESETS = {
        'today'   => 'Today',
        'week'    => 'This week',
        'month'   => 'This month',
        'quarter' => 'This quarter',
        'year'    => 'This year',
        'all'     => 'All time'
      }.freeze
      KEYS = (PRESETS.keys + ['custom']).freeze
      DEFAULT = 'month'

      # The comparison label shown after a delta ("vs last month").
      PREVIOUS_LABELS = {
        'today' => 'yesterday', 'week' => 'last week', 'month' => 'last month',
        'quarter' => 'last quarter', 'year' => 'last year', 'custom' => 'previous period'
      }.freeze

      # How far back All time and custom ranges may reach, so a hand-edited
      # URL cannot ask for a thousand years of daily buckets.
      EARLIEST = Date.new(2000, 1, 1)

      attr_reader :key, :from, :to

      def self.from_params(params, earliest: nil)
        p = params.respond_to?(:to_unsafe_h) ? params.to_unsafe_h : params.to_h
        p = p.with_indifferent_access
        new(key: p[:range], from: p[:from], to: p[:to], earliest: earliest)
      end

      # earliest: the first date with data, used for All time (a Date, or a
      # callable returning one so the query only runs when it is needed).
      # bucket: internal — the previous window is built with its parent's
      # bucket so the two series line up point for point.
      def initialize(key: DEFAULT, from: nil, to: nil, earliest: nil, bucket: nil)
        @key = KEYS.include?(key.to_s) ? key.to_s : DEFAULT
        @earliest = earliest
        @bucket = bucket
        @from, @to = resolve(parse_date(from), parse_date(to))
      end

      def today
        Time.zone.today
      end

      def custom?
        key == 'custom'
      end

      def all_time?
        key == 'all'
      end

      def label
        return PRESETS[key] unless custom?
        return from.strftime('%-d %b %Y') if from == to

        "#{from.strftime('%-d %b %Y')} – #{to.strftime('%-d %b %Y')}"
      end

      # Short form for card captions: "this month", "1 Sep – 30 Sep 2026".
      def phrase
        custom? ? label : PRESETS[key].downcase
      end

      def previous_label
        all_time? ? nil : PREVIOUS_LABELS[key]
      end

      def days
        (to - from).to_i + 1
      end

      def time_range
        from.in_time_zone.beginning_of_day..to.in_time_zone.end_of_day
      end

      # The comparison window: the same stretch of the period before. For a
      # calendar preset that is the same elapsed length at the start of the
      # previous unit (1–15 Oct against 1–15 Sep), capped at that unit's end;
      # for a custom range it is the equal-length run of days just before it.
      # All time has nothing before it.
      def previous
        return nil if all_time?
        return @previous if defined?(@previous)

        @previous =
          if custom?
            p_to = from - 1
            self.class.new(key: 'custom', from: p_to - (days - 1), to: p_to, bucket: bucket)
          else
            p_from = shift_back(from)
            p_to = [p_from + (days - 1), unit_end(p_from)].min
            self.class.new(key: 'custom', from: p_from, to: p_to, bucket: bucket)
          end
      end

      # Bucket size for charts. A preset keeps its natural unit even early in
      # the period — "This month" on the 1st is still a by-day chart, not an
      # hourly one. A custom range (and All time) is sized by its length, so a
      # chart holds roughly 7–40 points.
      PRESET_BUCKETS = { 'today' => :hour, 'week' => :day, 'month' => :day,
                         'quarter' => :week, 'year' => :month }.freeze

      def bucket
        @bucket ||= PRESET_BUCKETS[key] ||
                    case days
                    when 1 then :hour
                    when 2..62 then :day
                    when 63..186 then :week
                    when 187..(366 * 3) then :month
                    else :year
                    end
      end

      # The chart's x-axis: one entry per bucket, each with its own Time range.
      def buckets
        @buckets ||=
          case bucket
          when :hour
            last = from == today ? Time.zone.now.hour : 23
            (0..last).map do |h|
              start = from.in_time_zone.change(hour: h)
              { key: h, label: format('%02d:00', h), from: start, to: start.end_of_hour }
            end
          when :day
            (from..to).map do |d|
              { key: d, label: day_label(d), from: d.in_time_zone.beginning_of_day, to: d.in_time_zone.end_of_day }
            end
          when :week
            step_buckets(:beginning_of_week, 1.week) { |s| s.strftime('%-d %b') }
          when :month
            step_buckets(:beginning_of_month, 1.month) { |s| span_years? ? s.strftime("%b '%y") : s.strftime('%b') }
          else
            step_buckets(:beginning_of_year, 1.year) { |s| s.year.to_s }
          end
      end

      def labels
        buckets.map { |b| b[:label] }
      end

      # Folds per-day values ({ Date|String => Numeric }) into this range's
      # buckets. Every series on a summary is queried per day (or per hour for
      # a one-day range) and folded here, so the bucketing rules live in one
      # place instead of a MONTH()/YEAR() variant per panel.
      def bucketize(by_day)
        dated = by_day.each_with_object(Hash.new(0.0)) do |(k, v), h|
          h[k.is_a?(Date) ? k : Date.parse(k.to_s)] += v.to_f
        end
        buckets.map do |b|
          if bucket == :day
            dated[b[:key]]
          else
            (b[:from].to_date..b[:to].to_date).sum { |d| dated[d] }
          end
        end
      end

      # Sums a scope per day (or hour, for a one-day range) over this range
      # and returns one value per bucket.
      #   range.series(Payment.where(...), 'payments.created_at', 'SUM(payments.credit)')
      def series(scope, time_column, value_sql)
        if bucket == :hour
          hour_sql = Arel.sql("HOUR(#{time_column})")
          rows = scope.where(time_column => time_range).group(hour_sql).pluck(hour_sql, Arel.sql(value_sql))
          by_hour = rows.each_with_object(Hash.new(0.0)) { |(h, v), m| m[h.to_i] += v.to_f }
          buckets.map { |b| by_hour[b[:key]] }
        else
          date_sql = Arel.sql("DATE(#{time_column})")
          rows = scope.where(time_column => time_range).group(date_sql).pluck(date_sql, Arel.sql(value_sql))
          bucketize(rows.to_h)
        end
      end

      # A current-vs-previous pair for a comparison chart, already aligned:
      # the previous series is fitted to the current one's bucket count, so
      # yesterday's 24 hours lie under today's hours-so-far point for point.
      # previous is nil for All time.
      def comparison_series(scope, time_column, value_sql)
        cur = series(scope, time_column, value_sql)
        prev = previous && fit(previous.series(scope, time_column, value_sql), cur.size)
        { categories: labels, current: cur, previous: prev }
      end

      # Same as #comparison_series for a per-day hash source the caller has
      # already queried (e.g. a raw-SQL union): pass a block that, given a
      # SummaryRange, returns { Date => value } for it.
      def comparison_from
        cur = bucketize(yield(self))
        prev = previous && fit(previous.bucketize(yield(previous)), cur.size)
        { categories: labels, current: cur, previous: prev }
      end

      def fit(values, n)
        (Array(values) + Array.new(n, 0.0)).first(n)
      end

      # Echoed back in every payload, so the page can say which window its
      # figures cover and trust the server over its own request.
      def to_h
        {
          key: key, label: label, phrase: phrase,
          from: from.iso8601, to: to.iso8601, days: days,
          bucket: bucket, previous_label: previous_label,
          previous: previous && { from: previous.from.iso8601, to: previous.to.iso8601, label: previous.label }
        }
      end

      # Query params that reproduce this range, for links and the JSON fetch.
      def to_param
        custom? ? { range: key, from: from.iso8601, to: to.iso8601 } : { range: key }
      end

      # Relative change, in percent, from previous to current. nil when there
      # is no previous period or it was zero (a % change from 0 is undefined;
      # the page says "new" instead of an invented +100%).
      def self.change_pct(current, previous)
        return nil if previous.nil?

        p = previous.to_f
        return nil if p.zero?

        (((current.to_f - p) / p.abs) * 100).round(1)
      end

      private

      def resolve(c_from, c_to)
        t = today
        case key
        when 'today'   then [t, t]
        when 'week'    then [t.beginning_of_week, t]
        when 'month'   then [t.beginning_of_month, t]
        when 'quarter' then [t.beginning_of_quarter, t]
        when 'year'    then [t.beginning_of_year, t]
        when 'all'     then [[earliest_date, t].min, t]
        else
          f = c_from || t.beginning_of_month
          l = c_to || t
          f, l = l, f if f > l
          [[f, EARLIEST].max, [l, t].min].then { |a, b| a > b ? [b, b] : [a, b] }
        end
      end

      def earliest_date
        d = @earliest.respond_to?(:call) ? @earliest.call : @earliest
        d = d.to_date if d.respond_to?(:to_date)
        d.is_a?(Date) ? [d, EARLIEST].max : today.beginning_of_year
      end

      def parse_date(v)
        return v if v.is_a?(Date)
        return nil if v.blank?

        Date.iso8601(v.to_s)
      rescue ArgumentError
        nil
      end

      def shift_back(date)
        case key
        when 'today'   then date - 1
        when 'week'    then date - 7
        when 'month'   then date.prev_month
        when 'quarter' then date.prev_month(3)
        when 'year'    then date.prev_year
        else date - days
        end
      end

      def unit_end(date)
        case key
        when 'today'   then date
        when 'week'    then date.end_of_week
        when 'month'   then date.end_of_month
        when 'quarter' then date.end_of_quarter
        when 'year'    then date.end_of_year
        else date + (days - 1)
        end
      end

      def day_label(d)
        days <= 7 ? d.strftime('%a') : d.strftime('%-d %b')
      end

      def span_years?
        from.year != to.year
      end

      # Week/month/year buckets, clipped to the range at both ends.
      def step_buckets(align, step)
        out = []
        start = from.public_send(align)
        while start <= to
          finish = start + step - 1.day
          b_from = [start, from].max
          b_to = [finish, to].min
          out << { key: start, label: yield(start), from: b_from.in_time_zone.beginning_of_day, to: b_to.in_time_zone.end_of_day }
          start += step
        end
        out
      end
    end
  end
end
