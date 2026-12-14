class Expense < ApplicationRecord
  acts_as_paranoid
  include VoucherCode
  voucher_code :typed

  belongs_to :expense_type, optional: true
  belongs_to :account, optional: true
  belongs_to :expense_voucher, optional: true
  belongs_to :supplier, class_name: 'SysUser', optional: true
  has_many :expense_entries, dependent: :destroy
  has_many_attached :images

  has_many :follow_ups, as: :followable, dependent: :destroy
  accepts_nested_attributes_for :follow_ups, allow_destroy: true

  has_many :payment, as: :paymentable
  accepts_nested_attributes_for :expense_entries,reject_if: :all_blank, allow_destroy: true

  after_create :modify_salary_date_balance
  before_update :modify_salary_date_balance

  has_paper_trail ignore: [:updated_at]

  def modify_salary_date_balance
    if self.expense_entries.present?
        if created_at.strftime("%d%m%y")!=self.expense_entries.first.created_at.strftime("%d%m%y")
          self.expense_entries.update_all(created_at: self.created_at)
        end
    end
  end

  # The fields the expenses "index" CSV template asks for (date, type_wise,
  # paid_by, expense_remark). A bill has no such columns, so all four came out
  # blank in every export. Each mirrors its column in the bills list
  # (v2/zerobase/expenses/partials/_expenses_table), so the export says what the
  # screen says. Defined here rather than by editing the templates, which are
  # rows in each tenant's own database.
  def date
    created_at&.to_date
  end

  # "Rent: Cr 500.0, Dr 1200.0; Fuel: Dr 300.0" -- per expense type, like the
  # list's "Type wise" cell.
  def type_wise
    expense_entries.joins(:expense_type)
                   .group('expense_types.title')
                   .pluck('expense_types.title',
                          Arel.sql('COALESCE(SUM(expense_entries.credit), 0)'),
                          Arel.sql('COALESCE(SUM(COALESCE(expense_entries.debit, expense_entries.amount, 0)), 0)'))
                   .filter_map do |title, credit, debit|
                     parts = []
                     parts << "Cr #{credit.to_f.round(2)}" if credit.to_f.positive?
                     parts << "Dr #{debit.to_f.round(2)}" if debit.to_f.positive?
                     "#{title}: #{parts.join(', ')}" if parts.any?
                   end.join('; ')
  end

  def paid_by
    Account.where(id: expense_entries.distinct.pluck(:account_id)).pluck(:title).join(', ')
  end

  def expense_remark
    expense_entries.distinct.pluck(:comment).compact_blank.join(', ')
  end




  # Format the grouping key
  def self.date_format_for(filter)
    case filter
    when "today"
      "%Y-%m-%d-%H" # group by hour in the day
    when "yesterday"
      "%Y-%m-%d-%H" # group by hour in the day
    when "this_week"
      "%Y-%m-%d"    # group by day in week
    when "this_month"
      "%Y-%m-%d"    # group by day in month
    when "this_year"
      "%Y-%m"       # group by month in year
    when "full_cycle"
      "%Y"         # group by year
    else
      "%Y-%m-%d-%H" # default to group by hour in the day
    end
  end

  # Get the right date range for filtering
  def self.current_range_for(filter)
    case filter
    when "today"
      Time.current.beginning_of_day..Time.current.end_of_day
    when "yesterday"
      1.day.ago.beginning_of_day..1.day.ago.end_of_day
    when "this_week"
      Time.current.beginning_of_week..Time.current.end_of_week
    when "this_month"
      Time.current.beginning_of_month..Time.current.end_of_month
    when "this_year"
      Time.current.beginning_of_year..Time.current.end_of_year
    when "full_cycle"
      Time.at(0)..Time.current # all records from epoch start to now
    else
      Time.current.beginning_of_day..Time.current.end_of_day
    end
  end

  def self.previous_range_for(filter)
    case filter
    when "today"
      1.day.ago.beginning_of_day..1.day.ago.end_of_day
    when "yesterday"
      2.days.ago.beginning_of_day..2.days.ago.end_of_day
    when "this_week"
      1.week.ago.beginning_of_week..1.week.ago.end_of_week
    when "this_month"
      1.month.ago.beginning_of_month..1.month.ago.end_of_month
    when "this_year"
      1.year.ago.beginning_of_year..1.year.ago.end_of_year
    when "full_cycle"
      nil # no "previous" for full history
    else
      1.day.ago.beginning_of_day..1.day.ago.end_of_day
    end
  end
  
  # CREDIT only
  def self.chart_credit_data_all(filter = "today")
    format = date_format_for(filter)
    range  = current_range_for(filter)

    # Grouped data for chart
    credits = Payment.excluding_bill_accounts.where(created_at: range)
                    .group("DATE_FORMAT(created_at, '#{format}')")
                    .sum(:credit)

    total = credits.values.sum

    # Calculate comparison
    current_total  = Payment.excluding_bill_accounts.where(created_at: current_range_for(filter)).sum(:credit)
    previous_total = previous_range_for(filter) ? Payment.excluding_bill_accounts.where(created_at: previous_range_for(filter)).sum(:credit) : 0

    percentage_change =
  if previous_total.to_f > 0
    change = ((current_total - previous_total) / previous_total.to_f * 100).round(2)
    change.clamp(-100, 100)
  elsif current_total > 0
    100.0
  else
    0.0
  end


    {
      dates: credits.keys,
      credits: credits.values,
      totals: { credits: total },
      current_total: current_total,
      previous_total: previous_total,
      change_percentage: percentage_change
    }
  end

  # BALANCE only
  def self.chart_balance_data_all(filter = "today")
    format = date_format_for(filter)
    range  = current_range_for(filter)

    credits = Payment.excluding_bill_accounts.where(created_at: range)
                    .group("DATE_FORMAT(created_at, '#{format}')")
                    .sum(:credit)

    debits  = Payment.excluding_bill_accounts.where(created_at: range)
                    .group("DATE_FORMAT(created_at, '#{format}')")
                    .sum(:debit)

    balances = credits.merge(debits) { |_k, c, d| (c || 0) - (d || 0) }
    total = balances.values.sum

    # current vs previous totals
    current_total  = Payment.excluding_bill_accounts.where(created_at: current_range_for(filter)).sum("credit - debit")
    previous_total = previous_range_for(filter) ? Payment.excluding_bill_accounts.where(created_at: previous_range_for(filter)).sum("credit - debit") : 0

    percentage_change =
  if previous_total.to_f > 0
    change = ((current_total - previous_total) / previous_total.to_f * 100).round(2)
    change.clamp(-100, 100)
  elsif current_total > 0
    100.0
  else
    0.0
  end


    {
      dates: balances.keys,
      balances: balances.values,
      totals: { balances: total },
      current_total: current_total,
      previous_total: previous_total,
      change_percentage: percentage_change
    }
  end

  # DEBIT only
  def self.chart_debit_data_all(filter = "today")
    format = date_format_for(filter)
    range  = current_range_for(filter)

    debits = Payment.excluding_bill_accounts.where(created_at: range)
                    .group("DATE_FORMAT(created_at, '#{format}')")
                    .sum(:debit)

    total = debits.values.sum

    # current vs previous totals
    current_total  = Payment.excluding_bill_accounts.where(created_at: current_range_for(filter)).sum(:debit)
    previous_total = previous_range_for(filter) ? Payment.excluding_bill_accounts.where(created_at: previous_range_for(filter)).sum(:debit) : 0

    percentage_change =
  if previous_total.to_f > 0
    change = ((current_total - previous_total) / previous_total.to_f * 100).round(2)
    change.clamp(-100, 100)
  elsif current_total > 0
    100.0
  else
    0.0
  end


    {
      dates: debits.keys,
      debits: debits.values,
      totals: { debits: total },
      current_total: current_total,
      previous_total: previous_total,
      change_percentage: percentage_change
    }
  end

  # ALL together
  def self.chart_all_data_all(filter = "day")
    format = date_format_for(filter)
    range  = current_range_for(filter)

    credits = Payment.excluding_bill_accounts.where(created_at: range)
                    .group("DATE_FORMAT(created_at, '#{format}')")
                    .sum(:credit)

    debits  = Payment.excluding_bill_accounts.where(created_at: range)
                    .group("DATE_FORMAT(created_at, '#{format}')")
                    .sum(:debit)

    balances = credits.merge(debits) { |_k, c, d| (c || 0) - (d || 0) }

    {
      dates: credits.keys | debits.keys,
      credits: credits.values,
      debits: debits.values,
      balances: balances.values,
      totals: {
        credits: credits.values.sum,
        debits: debits.values.sum,
        balances: balances.values.sum
      }
    }
  end

end
