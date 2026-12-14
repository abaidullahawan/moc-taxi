class ExpenseType < ApplicationRecord
  acts_as_paranoid
  has_many :expense_vouchers
  has_many :expense_entry_vouchers
  has_many :expense_entries
  has_paper_trail ignore: [:updated_at]
  has_many :chart_of_account_links, as: :chartable
  validates :title, presence: true, uniqueness: { case_sensitive: false }

  belongs_to :parent, class_name: 'ExpenseType', optional: true
  # A type is never its own child, even where the data says so. The form used
  # to offer a type as its own parent, and a row saved that way
  # (aazestate_production id 1, 2026-09-24) put the type inside its own
  # `children`, so every recursive walk over the hierarchy -- the tree views,
  # descendant counts, all_descendants -- recursed until the stack ran out.
  has_many :children, -> { where('expense_types.parent_id <> expense_types.id') },
           class_name: 'ExpenseType', foreign_key: 'parent_id', dependent: :nullify

  validate :parent_must_not_form_a_loop

  # The top of the hierarchy. A type that is its own parent counts as a root
  # too: it has nowhere else to hang, and with `parent_id IS NULL` alone the
  # tree views found no root at all on aazestate_production and drew "No
  # voucher entries have been booked" over a table that had them.
  scope :roots, -> { where('expense_types.parent_id IS NULL OR expense_types.parent_id = expense_types.id') }

  def root?
    parent_id.nil? || parent_id == id
  end

  # Cycle-safe: `seen` stops a loop in the data (A -> B -> A) from recursing
  # forever, since the validation only guards records saved from now on.
  def all_descendants(seen = Set[id])
    children.includes(:children).flat_map do |child|
      next [] unless seen.add?(child.id)

      [child] + child.all_descendants(seen)
    end
  end

  def all_ancestors
    ancestors = []
    seen = Set[id]
    node = parent
    while node && seen.add?(node.id)
      ancestors << node
      node = node.parent
    end
    ancestors
  end
  
  def name
    title
  end

  def get_credit
    expense_entries.sum(:credit).to_f
  end

  def get_debit
    expense_entries.sum(:amount).to_f
  end

  def get_balance
    get_credit - get_debit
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
    ExpenseEntry.where(created_at: range)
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
               .sum(:amount)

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
               .sum(:amount)

    current_total  = expense_entry_scope(current_range_for(filter)).sum(:amount)
    previous_scope = previous_range_for(filter)
    previous_total = previous_scope ? expense_entry_scope(previous_scope).sum(:amount) : 0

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
               .sum(:amount)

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

  private

  # The parent may be neither this type nor anything filed under it: either
  # makes a loop, and the hierarchy has to end somewhere for the tree to draw.
  # Walks up from the chosen parent by id, with a visited set so an existing
  # loop elsewhere in the data cannot hang the check.
  def parent_must_not_form_a_loop
    return if parent_id.blank? || id.blank? || !parent_id_changed?

    if parent_id == id
      errors.add(:parent_id, "can't be the expense type itself")
      return
    end

    seen = Set.new
    node_id = parent_id
    while node_id && seen.add?(node_id)
      if node_id == id
        errors.add(:parent_id, "can't be one of this expense type's own sub-types")
        return
      end
      node_id = ExpenseType.with_deleted.where(id: node_id).pick(:parent_id)
    end
  end
end
