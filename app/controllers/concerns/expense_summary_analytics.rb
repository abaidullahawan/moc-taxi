# frozen_string_literal: true

# Query layer for the Expense Summary screen (expense_summaries#index).
#
# Mirrors SalesSummaryAnalytics and PurchaseSummaryAnalytics — same period
# handling, same "no figure is computed in a template" rule. The screen used to
# render hardcoded arrays (500M / 10B / 1.98B) with rand() deltas that changed
# on every reload; everything here is a query.
#
# Purchases buy stock you resell. Expenses are what it costs to keep the doors
# open, so the question is different: not "what did we buy" but
#
#   what are we spending to operate, and is it growing faster than sales?
#   which categories hold that spend, and which are accelerating?
#   which single costs are large enough to be worth questioning?
#
# Deliberately NOT shown, because the columns are empty in this database:
# paid/unpaid (every entry has credit = 0), status (null on all 691 rows) and
# account attribution (a single account). The screen this replaced displayed
# "Paid Expense 10B / Unpaid 1.98B" as invented constants. A panel that can
# only ever render one bar at 100%, or a split that is always 0/100, is worse
# than no panel: it reads as real. If those columns start carrying data, the
# figures belong here — not as placeholders until then.
module ExpenseSummaryAnalytics
  extend ActiveSupport::Concern

  # `amount` is the debit — what the expense cost. (`credit`, the settlement
  # side, is unpopulated in this database; see the note above.)
  SPEND_COLUMN = :amount

  private

  def expense_summary_period
    today = Date.current

    case params[:period]
    when 'today'   then range = today.all_day
    when 'week'    then range = today.all_week
    when 'quarter' then range = today.all_quarter
    when 'year'    then range = today.all_year
    when 'custom'
      from = parse_expense_date(params[:from]) || today.beginning_of_month
      to   = parse_expense_date(params[:to])   || today
      range = from.beginning_of_day..to.end_of_day
    else
      range = today.all_month
    end

    starts_at = range.first.to_time
    ends_at   = range.last.to_time

    # An in-progress period compared against a full previous one reads as a
    # collapse. Truncate at today and compare like against like.
    partial = range.last.to_date > today
    ends_at = today.end_of_day.to_time if partial

    span = ends_at - starts_at
    previous = (starts_at - span - 1.second)..(starts_at - 1.second)

    [starts_at..ends_at, previous, expense_period_label(starts_at..ends_at), partial]
  end

  def parse_expense_date(value)
    return nil if value.blank?

    Date.parse(value)
  rescue ArgumentError, TypeError
    nil
  end

  def expense_period_label(range)
    from = range.first.to_date
    to   = range.last.to_date

    return from.strftime('%-d %B %Y') if from == to
    return "#{from.strftime('%-d')}–#{to.strftime('%-d %B %Y')}" if from.month == to.month && from.year == to.year

    "#{from.strftime('%-d %b %Y')} – #{to.strftime('%-d %b %Y')}"
  end

  def expense_scope(range)
    ExpenseEntry.where(created_at: range)
  end

  # The headline figures. Expense is shown against the revenue it supported,
  # because PKR 500k of overhead means nothing until you know whether it sat
  # against PKR 1M of sales or PKR 10M.
  def expense_summary_headline(range, previous)
    current = expense_scope(range)
    prior   = expense_scope(previous)

    spend      = current.sum(SPEND_COLUMN).to_f
    spend_prev = prior.sum(SPEND_COLUMN).to_f
    entries    = current.count
    entries_prev = prior.count

    revenue = Sale.where(kind: 'Sale', created_at: range)
                                .sum(:total_bill).to_f
    revenue_prev = Sale.where(kind: 'Sale', created_at: previous)
                                     .sum(:total_bill).to_f

    ratio      = revenue.positive? ? (spend / revenue * 100) : 0.0
    ratio_prev = revenue_prev.positive? ? (spend_prev / revenue_prev * 100) : 0.0

    {
      spend: spend,
      spend_prev: spend_prev,
      entries: entries,
      entries_prev: entries_prev,
      average_entry: entries.positive? ? spend / entries : 0.0,
      average_entry_prev: entries_prev.positive? ? spend_prev / entries_prev : 0.0,
      categories: current.distinct.count(:expense_type_id),
      categories_prev: prior.distinct.count(:expense_type_id),
      revenue: revenue,
      # The number that makes the rest interpretable: overhead is only
      # meaningful against the trade it supported.
      expense_ratio: ratio,
      expense_ratio_prev: ratio_prev
    }
  end

  # Daily spend, for the trend chart. Zero-filled so a quiet day is a gap in
  # the line rather than a missing point that shortens the axis.
  def expense_summary_daily(range)
    rows = expense_scope(range)
           .group(Arel.sql('DATE(expense_entries.created_at)'))
           .sum(SPEND_COLUMN)

    (range.first.to_date..range.last.to_date).map do |date|
      { date: date, value: rows[date].to_f }
    end
  end

  # Spend by category, with movement against the previous period. This is the
  # panel that answers "where is it going", so it carries the comparison.
  def expense_summary_categories(range, previous)
    current = expense_scope(range).group(:expense_type_id).sum(SPEND_COLUMN)
    prior   = expense_scope(previous).group(:expense_type_id).sum(SPEND_COLUMN)
    counts  = expense_scope(range).group(:expense_type_id).count
    total   = current.values.sum.to_f

    titles = ExpenseType.where(id: current.keys).pluck(:id, :title).to_h

    current.map do |type_id, value|
      {
        id: type_id,
        name: titles[type_id] || 'Uncategorised',
        spend: value.to_f,
        spend_prev: prior[type_id].to_f,
        entries: counts[type_id].to_i,
        share: total.positive? ? (value.to_f / total * 100) : 0.0
      }
    end.sort_by { |c| -c[:spend] }
  end

  # The largest single entries. A category total hides a one-off; this is where
  # an unusual cost becomes visible and can be questioned. Each row carries its
  # share of the period so the reader can see whether one payment is dominating.
  def expense_summary_largest(range, limit: 8)
    total = expense_scope(range).sum(SPEND_COLUMN).to_f

    expense_scope(range)
      .includes(:expense_type)
      .order(Arel.sql('expense_entries.amount DESC'))
      .limit(limit)
      .map do |entry|
        amount = entry.amount.to_f
        {
          id: entry.id,
          date: entry.created_at.to_date,
          category: entry.expense_type&.title || 'Uncategorised',
          comment: entry.comment.presence,
          amount: amount,
          share: total.positive? ? (amount / total * 100) : 0.0
        }
      end
  end

  # Weekday shape — overheads that cluster on one day usually mean a standing
  # payment, and that is worth seeing.
  def expense_summary_weekdays(range)
    rows = expense_scope(range)
           .group(Arel.sql('DAYOFWEEK(expense_entries.created_at)'))
           .sum(SPEND_COLUMN)

    # MySQL DAYOFWEEK: 1 = Sunday. Rotate to a Monday-first week.
    order = [2, 3, 4, 5, 6, 7, 1]
    names = %w[Mon Tue Wed Thu Fri Sat Sun]

    order.each_with_index.map do |dow, i|
      { name: names[i], value: rows[dow].to_f }
    end
  end

  # The Reports tab: every entry, paginated.
  def expense_summary_transactions(range, page: 1, per: 25)
    scope = expense_scope(range).includes(:expense_type, :account)
    total = scope.count
    page  = page.to_i.clamp(1, [(total.to_f / per).ceil, 1].max)

    records = scope.order(created_at: :desc, id: :desc)
                   .offset((page - 1) * per).limit(per)
                   .map do |entry|
      {
        id: entry.id,
        date: entry.created_at,
        code: entry.code.presence || entry.id.to_s,
        category: entry.expense_type&.title || 'Uncategorised',
        account: entry.account&.title || '—',
        comment: entry.comment.presence,
        amount: entry.amount.to_f
      }
    end

    { records: records, total: total, page: page, per: per,
      pages: [(total.to_f / per).ceil, 1].max }
  end
end
