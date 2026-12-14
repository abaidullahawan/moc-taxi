# frozen_string_literal: true

module V2
  module Analytics
    # JSON for v2 user summary charts (today hourly credit/debit from LedgerBook, user status counts).
    class UsersDashboardPayload
      DEFAULT_CHART_HOURS = (9..16).to_a
      USER_STATUS_LABELS = %w[Active Passive Deleted].freeze
      CREDIT_DEBIT_GROUP_LABELS = %w[Supplier Customer Salesman Other Own Investor Investment].freeze

      # Which period the "Balance over time" panel is asking for. The filter is
      # applied HERE rather than in the browser: the client used to receive all
      # three grains on every request and switch between them locally, which
      # meant the segmented control was not really a filter at all and the
      # payload carried two periods nobody was looking at.
      OVERVIEW_GRAINS = %w[day month year].freeze
      DEFAULT_OVERVIEW_GRAIN = 'day'

      def self.call(request_params: {})
        new(request_params: request_params).call
      end

      def initialize(request_params: {})
        @p = request_params || {}
      end

      def call
        {
          today_credit_total: today_credit_total,
          today_debit_total: today_debit_total,
          today_credit_hourly: today_credit_hourly,
          today_debit_hourly: today_debit_hourly,
          credit_by_group: credit_by_group,
          debit_by_group: debit_by_group,
          user_status: user_status,
          recovery: {
            week: recovery_week,
            month: recovery_month,
            year: recovery_year
          },
          report: report_kpis,
          users_overview: users_overview
        }
      end

      private

      def tz
        Time.zone
      end

      def ledger_books
        @ledger_books ||= LedgerBook.all
      end

      def today_range
        tz.today.all_day
      end

      def yesterday_range
        (tz.today - 1).all_day
      end

      def today_credit_total
        ledger_books.where(created_at: today_range).sum(:credit).to_f
      end

      def today_debit_total
        ledger_books.where(created_at: today_range).sum(:debit).to_f
      end

      def today_credit_hourly
        hourly_credit_or_debit(:credit)
      end

      def today_debit_hourly
        hourly_credit_or_debit(:debit)
      end

      def credit_by_group
        amounts_by_user_group(:credit)
      end

      def debit_by_group
        amounts_by_user_group(:debit)
      end

      def amounts_by_user_group(column)
        rows = ledger_books
          .joins(:sys_user)
          .where(created_at: today_range)
          .group('sys_users.user_group')
          .sum(column)
        by_label = {}
        rows.each do |key, val|
          label = key.is_a?(Integer) ? SysUser.user_groups.key(key) : key.to_s
          by_label[label] = val.to_f if label.present?
        end
        series = CREDIT_DEBIT_GROUP_LABELS.map { |label| by_label[label] || 0.0 }
        { labels: CREDIT_DEBIT_GROUP_LABELS, series: series }
      end

      # `total` is reported alongside the three labelled buckets because
      # `status` is NULL on most rows in practice, so the buckets do NOT add
      # up to the number of users. Without the total the view can only show
      # three counts that silently describe a subset; with it, the remainder
      # can be named as unrecorded rather than folded into a real category.
      def user_status
        counts = SysUser.group(:status).count
        series = USER_STATUS_LABELS.map do |label|
          counts[label] || counts[label.to_sym] || counts[SysUser.statuses[label]] || 0
        end
        { labels: USER_STATUS_LABELS, series: series, total: SysUser.count }
      end

      def hourly_credit_or_debit(column)
        by_h = Hash.new(0.0)
        ledger_books.where(created_at: today_range).find_each do |record|
          amount = record.public_send(column).to_f
          next if amount.zero?

          hour = record.created_at.in_time_zone(tz).hour
          by_h[hour] += amount
        end

        chart_hours_for(by_h).map do |h|
          { x: format('%02d:00', h), y: by_h[h] }
        end
      end

      def chart_hours_for(by_h)
        active_hours = by_h.each_with_object([]) { |(h, v), arr| arr << h if v.positive? }
        return DEFAULT_CHART_HOURS if active_hours.empty?

        span_min = [active_hours.min, DEFAULT_CHART_HOURS.first].min
        span_max = [active_hours.max, DEFAULT_CHART_HOURS.last].max
        (span_min..span_max).to_a
      end

      def recovery_week
        cur_start = tz.now.beginning_of_week.to_date
        cur_end = cur_start + 6
        credit = (0..6).map { |i| day_column_sum(:credit, cur_start + i) }
        debit = (0..6).map { |i| day_column_sum(:debit, cur_start + i) }
        receivable, payable = daily_receivable_payable_series(cur_start, cur_end)
        {
          categories: %w[Mon Tue Wed Thu Fri Sat Sun],
          credit: credit,
          debit: debit,
          receivable: receivable,
          payable: payable
        }
      end

      def recovery_month
        t = tz.today
        days_in = Time.days_in_month(t.month, t.year)
        start_date = Date.new(t.year, t.month, 1)
        end_date = Date.new(t.year, t.month, days_in)
        credit = (1..days_in).map { |d| day_column_sum(:credit, Date.new(t.year, t.month, d)) }
        debit = (1..days_in).map { |d| day_column_sum(:debit, Date.new(t.year, t.month, d)) }
        receivable, payable = daily_receivable_payable_series(start_date, end_date)
        {
          categories: (1..days_in).map(&:to_s),
          credit: credit,
          debit: debit,
          receivable: receivable,
          payable: payable
        }
      end

      def recovery_year
        y = tz.today.year
        credit = (1..12).map do |m|
          s = Date.new(y, m, 1)
          e = s.end_of_month
          sum_column(:credit, s.in_time_zone.beginning_of_day..e.in_time_zone.end_of_day)
        end
        debit = (1..12).map do |m|
          s = Date.new(y, m, 1)
          e = s.end_of_month
          sum_column(:debit, s.in_time_zone.beginning_of_day..e.in_time_zone.end_of_day)
        end
        receivable = []
        payable = []
        (1..12).each do |m|
          s = Date.new(y, m, 1)
          e = s.end_of_month
          r_series, p_series = daily_receivable_payable_series(s, e)
          receivable << r_series.last
          payable << p_series.last
        end
        {
          categories: %w[Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec],
          credit: credit,
          debit: debit,
          receivable: receivable,
          payable: payable
        }
      end

      def daily_receivable_payable_series(start_date, end_date)
        range = start_date.beginning_of_day..end_date.end_of_day
        daily_net_by_date = ledger_daily_net_by_user(range)
        balances = baseline_balances(start_date)
        receivable = []
        payable = []

        (start_date..end_date).each do |d|
          apply_day_net_changes!(balances, daily_net_by_date[date_key(d)])
          r, p = receivable_payable_totals(balances)
          receivable << r
          payable << p
        end

        [receivable, payable]
      end

      def ledger_daily_net_by_user(range)
        date_sql = Arel.sql('DATE(ledger_books.created_at)')
        net_sql = Arel.sql('COALESCE(SUM(COALESCE(ledger_books.credit, 0) - COALESCE(ledger_books.debit, 0)), 0)')
        rows = ledger_books
          .where(created_at: range)
          .group(date_sql, :sys_user_id)
          .pluck(date_sql, :sys_user_id, net_sql)

        rows.each_with_object({}) do |(d, uid, net), memo|
          key = date_key(d)
          memo[key] ||= {}
          memo[key][uid] = net.to_f
        end
      end

      def baseline_balances(before_date)
        balances = SysUser.pluck(:id, :opening_balance).to_h.transform_values(&:to_f)
        cutoff = before_date.beginning_of_day

        ledger_books
          .where('ledger_books.created_at < ?', cutoff)
          .group(:sys_user_id)
          .sum(Arel.sql('COALESCE(ledger_books.credit, 0) - COALESCE(ledger_books.debit, 0)'))
          .each do |uid, net|
            balances[uid] = (balances[uid] || 0.0) + net.to_f
          end

        balances
      end

      def apply_day_net_changes!(balances, day_changes)
        return if day_changes.blank?

        day_changes.each do |uid, net|
          balances[uid] = (balances[uid] || 0.0) + net.to_f
        end
      end

      def receivable_payable_totals(balances)
        receivable = 0.0
        payable = 0.0

        balances.each_value do |b|
          b = b.to_f
          payable += b if b.positive?
          receivable += b.abs if b.negative?
        end

        [receivable, payable]
      end

      def date_key(d)
        return d.strftime('%Y-%m-%d') if d.is_a?(Date)
        return d.to_date.strftime('%Y-%m-%d') if d.respond_to?(:to_date)

        Date.parse(d.to_s).strftime('%Y-%m-%d')
      end

      def day_column_sum(column, date)
        sum_column(column, date.in_time_zone.all_day)
      end

      def sum_column(column, range)
        ledger_books.where(created_at: range).sum(column).to_f
      end

      # The grain the client asked for, validated against the whitelist so an
      # unknown value falls back to the default rather than reaching the
      # branch below as something unexpected.
      def overview_grain
        @overview_grain ||= begin
          asked = @p[:overview_grain].presence.to_s
          OVERVIEW_GRAINS.include?(asked) ? asked : DEFAULT_OVERVIEW_GRAIN
        end
      end

      # Only the requested grain is computed and sent, under a single `rows`
      # key. `grain` travels with it so the client can confirm which period it
      # is looking at rather than assuming its request was honoured.
      #
      # Both panels that read this — the Balance chart and the Reports table —
      # re-fetch when their control changes, so neither needs the other two
      # periods sitting in the payload.
      def users_overview
        {
          grain: overview_grain,
          rows: overview_rows_for_grain
        }
      end

      def overview_rows_for_grain
        case overview_grain
        when 'month' then overview_current_year_by_month
        when 'year'  then overview_by_year
        else              overview_current_month_by_day
        end
      end

      # Stops at TODAY, not at the end of the month. Emitting the rest of the
      # month as 0/0/0 made the chart draw a flat line across days that have
      # not happened, which reads as "nothing was taken in all month" rather
      # than "the month is not over yet". Same reasoning as the calendar's
      # future-day guard.
      def overview_current_month_by_day
        t = tz.today
        start_d = t.beginning_of_month.to_date
        end_d = t.to_date
        range = start_d.in_time_zone.beginning_of_day..end_d.in_time_zone.end_of_day
        credit_by_key, debit_by_key = overview_credit_debit_by_date(range)

        (start_d..end_d).map.with_index(1) do |d, idx|
          key = date_key(d)
          credit = (credit_by_key[key] || 0.0).to_f
          debit = (debit_by_key[key] || 0.0).to_f
          {
            index: idx,
            label: "#{d.day} #{d.strftime('%b')}",
            credit: credit,
            debit: debit,
            balance: credit - debit
          }
        end
      end

      def overview_current_year_by_month
        t = tz.today
        y = t.year
        range = Date.new(y, 1, 1).in_time_zone.beginning_of_day..Date.new(y, 12, 31).in_time_zone.end_of_day
        month_sql = Arel.sql('MONTH(ledger_books.created_at)')
        credit_rows = ledger_books.where(created_at: range).group(month_sql).sum(:credit)
        debit_rows = ledger_books.where(created_at: range).group(month_sql).sum(:debit)

        # Stops at the current month, for the same reason the day series stops
        # at today — the remaining months of the year have not happened.
        (1..t.month).map do |m|
          credit = (credit_rows[m] || credit_rows[m.to_s] || 0).to_f
          debit = (debit_rows[m] || debit_rows[m.to_s] || 0).to_f
          {
            index: m,
            label: Date::MONTHNAMES[m],
            credit: credit,
            debit: debit,
            balance: credit - debit
          }
        end
      end

      def overview_by_year
        t = tz.today
        y = t.year
        start_y = y - 4
        range = Date.new(start_y, 1, 1).in_time_zone.beginning_of_day..Date.new(y, 12, 31).in_time_zone.end_of_day
        year_sql = Arel.sql('YEAR(ledger_books.created_at)')
        credit_rows = ledger_books.where(created_at: range).group(year_sql).sum(:credit)
        debit_rows = ledger_books.where(created_at: range).group(year_sql).sum(:debit)

        (start_y..y).map.with_index(1) do |yr, idx|
          credit = (credit_rows[yr] || credit_rows[yr.to_s] || 0).to_f
          debit = (debit_rows[yr] || debit_rows[yr.to_s] || 0).to_f
          {
            index: idx,
            label: yr.to_s,
            credit: credit,
            debit: debit,
            balance: credit - debit
          }
        end
      end

      def overview_credit_debit_by_date(range)
        date_sql = Arel.sql('DATE(ledger_books.created_at)')
        credit_rows = ledger_books.where(created_at: range).group(date_sql).sum(:credit)
        debit_rows = ledger_books.where(created_at: range).group(date_sql).sum(:debit)
        credit_by_key = credit_rows.each_with_object({}) { |(d, v), m| m[date_key(d)] = v.to_f }
        debit_by_key = debit_rows.each_with_object({}) { |(d, v), m| m[date_key(d)] = v.to_f }
        [credit_by_key, debit_by_key]
      end

      def report_kpis
        today_c = today_credit_total
        yest_c = sum_column(:credit, yesterday_range)
        today_d = today_debit_total
        yest_d = sum_column(:debit, yesterday_range)
        today_bal = today_c - today_d
        yest_bal = yest_c - yest_d

        t = tz.today
        cur_w_start = t.beginning_of_week.beginning_of_day
        cur_w_end = t.end_of_week.end_of_day
        prev_w_start = (t.beginning_of_week - 7.days).beginning_of_day
        prev_w_end = (t.end_of_week - 7.days).end_of_day
        w_prev_bal = balance_for_range(prev_w_start..prev_w_end)
        w_cur_bal = balance_for_range(cur_w_start..cur_w_end)

        {
          today_credit: today_c,
          today_credit_vs_yesterday_pct: pct_change(yest_c, today_c),
          today_debit: today_d,
          today_debit_vs_yesterday_pct: pct_change(yest_d, today_d),
          today_balance: today_bal,
          today_balance_vs_yesterday_pct: pct_change(yest_bal, today_bal),
          week_previous_balance: w_prev_bal,
          week_current_balance: w_cur_bal,
          week_change_pct: pct_change(w_prev_bal, w_cur_bal)
        }
      end

      def balance_for_range(range)
        sum_column(:credit, range) - sum_column(:debit, range)
      end

      def pct_change(old_val, new_val)
        o = old_val.to_f
        n = new_val.to_f
        return 0.0 if o <= 0 && n <= 0
        return 100.0 if o <= 0 && n.positive?

        (((n - o) / o) * 100.0).round(1)
      end
    end
  end
end
