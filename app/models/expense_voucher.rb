class ExpenseVoucher < ApplicationRecord
  acts_as_paranoid
  include VoucherCode
  voucher_code :typed
  belongs_to :expense_type, optional: true
  has_many :expense_entry_vouchers, -> { with_deleted }
  has_many :expenses, dependent: :destroy
  has_many :follow_ups, as: :followable, dependent: :destroy
  accepts_nested_attributes_for :follow_ups, allow_destroy: true


  accepts_nested_attributes_for :expense_entry_vouchers, reject_if: :all_blank, allow_destroy: true

  # Soft delete associated expense_entry_vouchers when parent is soft deleted
  before_destroy :soft_delete_expense_entry_vouchers
  after_restore :restore_expense_entry_vouchers

  def soft_delete_expense_entry_vouchers
    # Soft delete all associated expense_entry_vouchers when parent is destroyed
    # Since both models use acts_as_paranoid, calling destroy will soft delete them
    expense_entry_vouchers.each(&:destroy)
  end

  def restore_expense_entry_vouchers
    expense_entry_vouchers.only_deleted.find_each(&:restore)
  end

  def really_destroy!
    expense_entry_vouchers.with_deleted.find_each(&:really_destroy!)
    super
  end

  has_paper_trail ignore: [:updated_at]

  # The fields the expense_vouchers CSV templates ask for (voucher_date, credit,
  # debit). A voucher has no such columns, so those three came out blank in
  # every export. Defined here rather than by editing the templates, which are
  # rows in each tenant's own database.
  #
  # The form's "Voucher date" is written to created_at.
  def voucher_date
    created_at&.to_date
  end

  # Summed through ExpenseEntryVoucher's default scope, NOT the association
  # above: that one is `with_deleted`, and would add back lines that were
  # removed from the voucher.
  def credit
    ExpenseEntryVoucher.where(expense_voucher_id: id).sum(:credit).to_f
  end

  def debit
    ExpenseEntryVoucher.where(expense_voucher_id: id).sum(:debit).to_f
  end

  def self.supports_balance_charts?
    false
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

  def self.expense_entry_scope(range)
    ExpenseEntryVoucher.where(created_at: range)
  end

  # CREDIT only
  def self.chart_credit_data_all(filter = "today")
    format = date_format_for(filter)
    range  = current_range_for(filter)

    credits = expense_entry_scope(range)
                 .group("DATE_FORMAT(created_at, '#{format}')")
                 .sum(:credit)

    current_total  = expense_entry_scope(current_range_for(filter)).sum(:credit)
    previous_scope = previous_range_for(filter)
    previous_total = previous_scope ? expense_entry_scope(previous_scope).sum(:credit) : 0

    percentage_change = if previous_total.to_f.positive?
                          change = ((current_total - previous_total) / previous_total.to_f * 100).round(2)
                          change.clamp(-100, 100)
                        elsif current_total.to_f.positive?
                          100.0
                        else
                          0.0
                        end

    {
      dates: credits.keys,
      credits: credits.values,
      totals: { credits: credits.values.sum },
      current_total: current_total.to_f,
      previous_total: previous_total.to_f,
      change_percentage: percentage_change
    }
  end

  # BALANCE only
  def self.chart_balance_data_all(filter = "today")
    format = date_format_for(filter)
    range  = current_range_for(filter)

    credits = expense_entry_scope(range)
                .group("DATE_FORMAT(created_at, '#{format}')")
                .sum(:credit)

    debits = expense_entry_scope(range)
               .group("DATE_FORMAT(created_at, '#{format}')")
               .sum(:debit)

    balances = credits.merge(debits) { |_k, c, d| (c || 0) - (d || 0) }

    current_total  = expense_entry_scope(current_range_for(filter)).sum(Arel.sql('COALESCE(credit,0) - COALESCE(debit,0)'))
    previous_scope = previous_range_for(filter)
    previous_total = previous_scope ? expense_entry_scope(previous_scope).sum(Arel.sql('COALESCE(credit,0) - COALESCE(debit,0)')) : 0

    percentage_change = if previous_total.to_f.positive?
                          change = ((current_total - previous_total) / previous_total.to_f * 100).round(2)
                          change.clamp(-100, 100)
                        elsif current_total.to_f.positive?
                          100.0
                        else
                          0.0
                        end

    {
      dates: balances.keys,
      balances: balances.values,
      totals: { balances: balances.values.sum },
      current_total: current_total.to_f,
      previous_total: previous_total.to_f,
      change_percentage: percentage_change
    }
  end

  # DEBIT only
  def self.chart_debit_data_all(filter = "today")
    format = date_format_for(filter)
    range  = current_range_for(filter)

    debits = expense_entry_scope(range)
               .group("DATE_FORMAT(created_at, '#{format}')")
               .sum(:debit)

    current_total  = expense_entry_scope(current_range_for(filter)).sum(:debit)
    previous_scope = previous_range_for(filter)
    previous_total = previous_scope ? expense_entry_scope(previous_scope).sum(:debit) : 0

    percentage_change = if previous_total.to_f.positive?
                          change = ((current_total - previous_total) / previous_total.to_f * 100).round(2)
                          change.clamp(-100, 100)
                        elsif current_total.to_f.positive?
                          100.0
                        else
                          0.0
                        end

    {
      dates: debits.keys,
      debits: debits.values,
      totals: { debits: debits.values.sum },
      current_total: current_total.to_f,
      previous_total: previous_total.to_f,
      change_percentage: percentage_change
    }
  end

  # ALL together
  def self.chart_all_data_all(filter = "day")
    format = date_format_for(filter)
    range  = current_range_for(filter)

    credits = expense_entry_scope(range)
                .group("DATE_FORMAT(created_at, '#{format}')")
                .sum(:credit)

    debits = expense_entry_scope(range)
               .group("DATE_FORMAT(created_at, '#{format}')")
               .sum(:debit)

    balances = credits.merge(debits) { |_k, c, d| (c || 0) - (d || 0) }

    {
      dates: (credits.keys | debits.keys),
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
