module DashboardAnalytics
  extend ActiveSupport::Concern

  def get_data_for_stock_report
    high_stock_products = Product.order(stock: :desc).limit(25)
    low_stock_products  = Product.order(stock: :asc).limit(25)

    {
      high: high_stock_products.map { |p| { name: p.title, stock: p.stock } },
      low:  low_stock_products.map  { |p| { name: p.title, stock: p.stock } }
    }
  end

  def sale_report_chart_data
    # Memoised per request: combine_report_chart_data calls this again, so the
    # three grouped sums behind it ran twice for one page.
    return @_sale_report_chart_data if defined?(@_sale_report_chart_data)

    @_sale_report_chart_data = begin
    now = Time.zone.now
    year = now.year
    month = now.month
    days_in_month = Time.days_in_month(month, year)

    scope = Sale.where(kind: 'Sale')

    daily_hash = scope
      .where(created_at: now.all_month)
      .group(Arel.sql("EXTRACT(DAY FROM sales.created_at)"))
      .sum(:total_bill)

    monthly_hash = scope
      .where("EXTRACT(YEAR FROM sales.created_at) = ?", year)
      .group(Arel.sql("EXTRACT(MONTH FROM sales.created_at)"))
      .sum(:total_bill)

    yearly_hash = scope
      .group(Arel.sql("EXTRACT(YEAR FROM sales.created_at)"))
      .sum(:total_bill)

    daily_by_day = normalize_grouped_sum_to_int_keys(daily_hash)
    daily_series = (1..days_in_month).map { |d| daily_by_day[d] || 0.0 }

    monthly_by_m = normalize_grouped_sum_to_int_keys(monthly_hash)
    monthly_series = (1..12).map { |m| monthly_by_m[m] || 0.0 }

    trailing_series = trailing_daily_series(scope, :total_bill, "sales.created_at")

    yearly_pairs = yearly_hash.map { |k, v| [k.to_i, v.to_f] }.sort_by(&:first)
    if yearly_pairs.empty?
      { daily: daily_series, trailing: trailing_series, monthly: monthly_series, yearly_labels: [year.to_s], yearly_totals: [0.0] }
    else
      {
        daily: daily_series,
        trailing: trailing_series,
        monthly: monthly_series,
        yearly_labels: yearly_pairs.map { |y, _| y.to_s },
        yearly_totals: yearly_pairs.map { |_, t| t }
      }
    end
    end
  end

  def expense_report_chart_data
    return @_expense_report_chart_data if defined?(@_expense_report_chart_data)

    @_expense_report_chart_data = begin
    now = Time.zone.now
    year = now.year
    month = now.month
    days_in_month = Time.days_in_month(month, year)

    scope = ExpenseEntry.all

    daily_hash = scope
      .where(created_at: now.all_month)
      .group(Arel.sql("EXTRACT(DAY FROM expense_entries.created_at)"))
      .sum(:amount)

    monthly_hash = scope
      .where("EXTRACT(YEAR FROM expense_entries.created_at) = ?", year)
      .group(Arel.sql("EXTRACT(MONTH FROM expense_entries.created_at)"))
      .sum(:amount)

    yearly_hash = scope
      .group(Arel.sql("EXTRACT(YEAR FROM expense_entries.created_at)"))
      .sum(:amount)

    daily_by_day = normalize_grouped_sum_to_int_keys(daily_hash)
    daily_series = (1..days_in_month).map { |d| daily_by_day[d] || 0.0 }

    monthly_by_m = normalize_grouped_sum_to_int_keys(monthly_hash)
    monthly_series = (1..12).map { |m| monthly_by_m[m] || 0.0 }

    trailing_series = trailing_daily_series(scope, :amount, "expense_entries.created_at")

    yearly_pairs = yearly_hash.map { |k, v| [k.to_i, v.to_f] }.sort_by(&:first)
    if yearly_pairs.empty?
      { daily: daily_series, trailing: trailing_series, monthly: monthly_series, yearly_labels: [year.to_s], yearly_totals: [0.0] }
    else
      {
        daily: daily_series,
        trailing: trailing_series,
        monthly: monthly_series,
        yearly_labels: yearly_pairs.map { |y, _| y.to_s },
        yearly_totals: yearly_pairs.map { |_, t| t }
      }
    end
    end
  end

	def purchase_report_chart_data
    return @_purchase_report_chart_data if defined?(@_purchase_report_chart_data)

    @_purchase_report_chart_data = begin
    now = Time.zone.now
    year = now.year
    month = now.month
    days_in_month = Time.days_in_month(month, year)

    scope = Purchase.where(kind: 'Purchase')

    daily_hash = scope
      .where(created_at: now.all_month)
      .group(Arel.sql("EXTRACT(DAY FROM purchases.created_at)"))
      .sum(:total_bill)

    monthly_hash = scope
      .where("EXTRACT(YEAR FROM purchases.created_at) = ?", year)
      .group(Arel.sql("EXTRACT(MONTH FROM purchases.created_at)"))
      .sum(:total_bill)

    yearly_hash = scope
      .group(Arel.sql("EXTRACT(YEAR FROM purchases.created_at)"))
      .sum(:total_bill)

    daily_by_day = normalize_grouped_sum_to_int_keys(daily_hash)
    daily_series = (1..days_in_month).map { |d| daily_by_day[d] || 0.0 }

    monthly_by_m = normalize_grouped_sum_to_int_keys(monthly_hash)
    monthly_series = (1..12).map { |m| monthly_by_m[m] || 0.0 }

    trailing_series = trailing_daily_series(scope, :total_bill, "purchases.created_at")

    yearly_pairs = yearly_hash.map { |k, v| [k.to_i, v.to_f] }.sort_by(&:first)
    if yearly_pairs.empty?
      { daily: daily_series, trailing: trailing_series, monthly: monthly_series, yearly_labels: [year.to_s], yearly_totals: [0.0] }
    else
      {
        daily: daily_series,
        trailing: trailing_series,
        monthly: monthly_series,
        yearly_labels: yearly_pairs.map { |y, _| y.to_s },
        yearly_totals: yearly_pairs.map { |_, t| t }
      }
    end
    end
  end

	def salary_report_chart_data
    now = Time.zone.now
    year = now.year
    month = now.month
    days_in_month = Time.days_in_month(month, year)

    # Total paid per Salary row: what each payment booked (Salary#booked_amount).
    scope = Salary.all
    sum_expr = Salary.booked_amount_sql

    daily_hash = scope
      .where(created_at: now.all_month)
      .group(Arel.sql("EXTRACT(DAY FROM salaries.created_at)"))
      .sum(sum_expr)

    monthly_hash = scope
      .where("EXTRACT(YEAR FROM salaries.created_at) = ?", year)
      .group(Arel.sql("EXTRACT(MONTH FROM salaries.created_at)"))
      .sum(sum_expr)

    yearly_hash = scope
      .group(Arel.sql("EXTRACT(YEAR FROM salaries.created_at)"))
      .sum(sum_expr)

    daily_by_day = normalize_grouped_sum_to_int_keys(daily_hash)
    daily_series = (1..days_in_month).map { |d| daily_by_day[d] || 0.0 }

    monthly_by_m = normalize_grouped_sum_to_int_keys(monthly_hash)
    monthly_series = (1..12).map { |m| monthly_by_m[m] || 0.0 }

    yearly_pairs = yearly_hash.map { |k, v| [k.to_i, v.to_f] }.sort_by(&:first)
    if yearly_pairs.empty?
      { daily: daily_series, monthly: monthly_series, yearly_labels: [year.to_s], yearly_totals: [0.0] }
    else
      {
        daily: daily_series,
        monthly: monthly_series,
        yearly_labels: yearly_pairs.map { |y, _| y.to_s },
        yearly_totals: yearly_pairs.map { |_, t| t }
      }
    end
  end

	  # Stacked monthly/yearly charts: salary, sale, purchase, expense (uses same logic as individual report methods).
  def combine_report_chart_data
    sale = sale_report_chart_data
    expense = expense_report_chart_data
    purchase = purchase_report_chart_data
    salary = salary_report_chart_data

    {
      monthly: {
        salary: salary[:monthly],
        sale: sale[:monthly],
        purchase: purchase[:monthly],
        expense: expense[:monthly]
      },
      yearly: combine_report_yearly_series(salary, sale, purchase, expense)
    }
  end

  # JSON for dashboard calendar widget:
  # { meta:, calendar: { "YYYY-MM-DD" => { sale, purchase, expense, salary, ledger_debit, ledger_credit,
  #                                         staff_ledger_debit, staff_ledger_credit, payment_debit_out, payment_credit_in } } }.
  # Ledger/staff ledger from LedgerBook / StaffLedgerBook. payment_* from Payment (dashboard “Total Debit Out” / “Total Credit In”).
  def dashboard_calendar_payload(request_params)
    raw = request_params.respond_to?(:to_unsafe_h) ? request_params.to_unsafe_h : request_params.to_h
    p = raw.with_indifferent_access

    calendar_year = p[:calendar_year].presence&.to_i || Time.current.year
    calendar_month = p[:calendar_month].presence&.to_i || Time.current.month
    unless Date.valid_date?(calendar_year, calendar_month, 1)
      calendar_year = Time.current.year
      calendar_month = Time.current.month
    end

    {
      meta: {
        calendar_year: calendar_year,
        calendar_month: calendar_month
      },
      calendar: dashboard_calendar_month_hash(calendar_year, calendar_month),
      # Per-day transaction counts, for the calendar's activity indicator. Kept
      # separate from the amount hash above so the existing shape is unchanged
      # for anything already reading it.
      counts: dashboard_calendar_counts_hash(calendar_year, calendar_month),
      # Individual entries for the day ledger. Only for the selected day: a
      # month of rows would be a large payload to send for the one day that is
      # actually displayed.
      entries: dashboard_calendar_entries(p[:calendar_day].presence)
    }
  end

  # Rows for the day ledger: time, accounting type, description, signed amount.
  # Reads the same six tables the month totals come from, so a day's entries
  # always sum to the totals that day's cell shows.
  #
  # Types are the app's own accounting vocabulary — Sale / Purchase / Expense /
  # Salary / Ledger Credit / Ledger Debit / Staff Ledger Credit / Staff Ledger
  # Debit — not renamed for display.
  def dashboard_calendar_entries(day_key)
    return [] if day_key.blank?

    begin
      day = Date.parse(day_key.to_s)
    rescue ArgumentError, TypeError
      return []
    end

    range = day.beginning_of_day..day.end_of_day
    rows = []

    # The split invoice tables, as the month totals (dashboard_calendar_month_hash)
    # read them, so a day's entries add up to its cell.
    [[Sale.where(kind: 'Sale'), true], [Purchase.where(kind: 'Purchase'), false]].each do |scope, sale|
      scope.where(created_at: range).limit(120)
           .pluck(:created_at, :total_bill, :bill_no, :comment).each do |at, amount, bill_no, comment|
        rows << {
          at: at, type: sale ? 'Sale' : 'Purchase', direction: sale ? 'credit' : 'debit',
          description: bill_no.presence || comment.presence || (sale ? 'Customer sale' : 'Supplier purchase'),
          amount: amount.to_f
        }
      end
    end

    ExpenseEntry.where(created_at: range).limit(120)
                .pluck(:created_at, :amount, :comment, :expense_type_id).each do |at, amount, comment, type_id|
      rows << {
        at: at, type: 'Expense', direction: 'debit',
        description: expense_type_titles[type_id] || comment.presence || 'Operating expense',
        amount: amount.to_f
      }
    end

    Salary.where(created_at: range).limit(60)
          .pluck(:created_at, :paid_salary, :advance).each do |at, paid, advance|
      total = paid.to_f + advance.to_f
      next if total.zero?

      rows << { at: at, type: 'Salary', direction: 'debit',
                description: 'Staff salary', amount: total }
    end

    LedgerBook.where(created_at: range).limit(120)
              .pluck(:created_at, :debit, :credit, :comment).each do |at, debit, credit, comment|
      if debit.to_f.positive?
        rows << { at: at, type: 'Ledger Debit', direction: 'debit',
                  description: comment.presence || 'Account payment', amount: debit.to_f }
      end
      if credit.to_f.positive?
        rows << { at: at, type: 'Ledger Credit', direction: 'credit',
                  description: comment.presence || 'Account receipt', amount: credit.to_f }
      end
    end

    StaffLedgerBook.where(created_at: range).limit(60)
                   .pluck(:created_at, :debit, :credit).each do |at, debit, credit|
      if debit.to_f.positive?
        rows << { at: at, type: 'Staff Ledger Debit', direction: 'debit',
                  description: 'Staff account', amount: debit.to_f }
      end
      if credit.to_f.positive?
        rows << { at: at, type: 'Staff Ledger Credit', direction: 'credit',
                  description: 'Staff account', amount: credit.to_f }
      end
    end

    rows.sort_by { |r| r[:at] || Time.zone.now }
        .map { |r| r.merge(at: r[:at]&.strftime('%H:%M') || '--:--') }
  end

  def expense_type_titles
    @expense_type_titles ||= ExpenseType.pluck(:id, :title).to_h
  end

  # Transaction counts per day. Separate queries from the sums because COUNT
  # over a joined SUM would double-count, and because ledger rows contribute to
  # both directions from a single row.
  def dashboard_calendar_counts_hash(year, month)
    start_date = Date.new(year, month, 1)
    range = start_date.beginning_of_day..start_date.end_of_month.end_of_day

    counted = [
      [Sale.where(kind: 'Sale', created_at: range), 'sales'],
      [Purchase.where(kind: 'Purchase', created_at: range), 'purchases'],
      [ExpenseEntry.where(created_at: range), 'expense_entries'],
      [Salary.where(created_at: range), 'salaries'],
      [LedgerBook.where(created_at: range), 'ledger_books'],
      [StaffLedgerBook.where(created_at: range), 'staff_ledger_books']
    ]

    totals = Hash.new(0)
    counted.each do |relation, table|
      date_sql = Arel.sql("DATE(#{table}.created_at)")
      relation.group(date_sql).pluck(date_sql, Arel.sql('COUNT(*)')).each do |d, n|
        totals[dashboard_calendar_date_key(d)] += n.to_i
      end
    end
    totals
  end

  private

  def normalize_grouped_sum_to_int_keys(hash)
    hash.each_with_object({}) { |(k, v), memo| memo[k.to_i] = v.to_f }
  end

  # Daily totals over a rolling window ending today, oldest first.
  #
  # The KPI sparklines used to plot a month-to-date slice of :daily, which on
  # the 1st gave one point and on the 2nd gave two — a single straight segment
  # with no shape to read. A trailing window always carries the same number of
  # real days, so the cards show an actual trend regardless of the date.
  def trailing_daily_series(scope, column, date_column, days: 30)
    last_day  = Time.zone.now.to_date
    first_day = last_day - (days - 1)
    period_daily_series(scope, column, date_column, first_day, last_day)
  end

  def period_daily_series(scope, column, date_column, first_day, last_day)
    totals = scope
      .where(created_at: first_day.beginning_of_day..last_day.end_of_day)
      .group(Arel.sql("DATE(#{date_column})"))
      .sum(column)

    by_date = totals.each_with_object({}) do |(k, v), memo|
      memo[k.to_date] = v.to_f
    rescue StandardError
      next
    end

    (first_day..last_day).map { |d| by_date[d] || 0.0 }
  end

	def combine_report_yearly_series(salary_payload, sale_payload, purchase_payload, expense_payload)
    maps = [
      yearly_totals_hash(salary_payload),
      yearly_totals_hash(sale_payload),
      yearly_totals_hash(purchase_payload),
      yearly_totals_hash(expense_payload)
    ]

    raw_years = maps.flat_map(&:keys).map { |k| k.to_s.to_i }.uniq
    max_y = Time.zone.now.year
    min_y = raw_years.any? ? raw_years.min : max_y
    min_y = [min_y, max_y].min

    labels = (min_y..max_y).map(&:to_s)

    {
      labels: labels,
      salary: labels.map { |y| maps[0][y] || 0.0 },
      sale: labels.map { |y| maps[1][y] || 0.0 },
      purchase: labels.map { |y| maps[2][y] || 0.0 },
      expense: labels.map { |y| maps[3][y] || 0.0 }
    }
  end

  def yearly_totals_hash(payload)
    payload[:yearly_labels].zip(payload[:yearly_totals]).to_h.transform_keys(&:to_s).transform_values(&:to_f)
  end

  def dashboard_calendar_month_hash(year, month)
    start_date = Date.new(year, month, 1)
    end_date = start_date.end_of_month
    range = start_date.beginning_of_day..end_date.end_of_day

    sale_h      = dashboard_calendar_daily_sum(Sale.where(kind: 'Sale', created_at: range), 'sales', :total_bill)
    purchase_h  = dashboard_calendar_daily_sum(Purchase.where(kind: 'Purchase', created_at: range), 'purchases', :total_bill)
    expense_h   = dashboard_calendar_daily_sum(ExpenseEntry.where(created_at: range), 'expense_entries', :amount)

    salary_date = Arel.sql('DATE(salaries.created_at)')
    salary_amt  = Arel.sql("COALESCE(SUM(#{Salary::BOOKED_AMOUNT_SQL}), 0)")
    salary_h = Salary.where(created_at: range)
      .group(salary_date)
      .pluck(salary_date, salary_amt)
      .to_h
      .transform_keys { |d| dashboard_calendar_date_key(d) }
      .transform_values(&:to_f)

    ledger_debit_h       = dashboard_calendar_daily_sum(LedgerBook.where(created_at: range), 'ledger_books', :debit)
    ledger_credit_h      = dashboard_calendar_daily_sum(LedgerBook.where(created_at: range), 'ledger_books', :credit)
    staff_ledger_debit_h = dashboard_calendar_daily_sum(StaffLedgerBook.where(created_at: range), 'staff_ledger_books', :debit)
    staff_ledger_credit_h =
      dashboard_calendar_daily_sum(StaffLedgerBook.where(created_at: range), 'staff_ledger_books', :credit)

    payment_debit_h = dashboard_calendar_daily_sum(Payment.excluding_bill_accounts.where(created_at: range), 'payments', :debit)
    payment_credit_h = dashboard_calendar_daily_sum(Payment.excluding_bill_accounts.where(created_at: range), 'payments', :credit)

    cal = {}
    (start_date..end_date).each do |d|
      key = d.strftime('%Y-%m-%d')
      cal[key] = {
        sale: (sale_h[key] || 0.0).to_f,
        purchase: (purchase_h[key] || 0.0).to_f,
        expense: (expense_h[key] || 0.0).to_f,
        salary: (salary_h[key] || 0.0).to_f,
        ledger_debit: (ledger_debit_h[key] || 0.0).to_f,
        ledger_credit: (ledger_credit_h[key] || 0.0).to_f,
        staff_ledger_debit: (staff_ledger_debit_h[key] || 0.0).to_f,
        staff_ledger_credit: (staff_ledger_credit_h[key] || 0.0).to_f,
        payment_debit_out: (payment_debit_h[key] || 0.0).to_f,
        payment_credit_in: (payment_credit_h[key] || 0.0).to_f
      }
    end
    cal
  end

  def dashboard_calendar_daily_sum(relation, table, sum_column)
    date_sql = Arel.sql("DATE(#{table}.created_at)")
    sum_sql = Arel.sql("COALESCE(SUM(#{table}.#{sum_column}), 0)")
    relation
      .group(date_sql)
      .pluck(date_sql, sum_sql)
      .to_h
      .transform_keys { |d| dashboard_calendar_date_key(d) }
      .transform_values(&:to_f)
  end

  def dashboard_calendar_date_key(d)
    return d.strftime('%Y-%m-%d') if d.is_a?(Date)
    return d.to_date.strftime('%Y-%m-%d') if d.respond_to?(:to_date)

    Date.parse(d.to_s).strftime('%Y-%m-%d')
  end
end