class SysUser < ApplicationRecord
  include CoreSeedFilter
  acts_as_paranoid
  has_one_attached :profile_image
  has_one_attached :nom_image
  belongs_to :user_type
  has_one :contact, as: :contactable, dependent: :destroy
  has_many :ledger_books
  has_many :orders
  has_many :sale_orders
  has_many :purchase_orders
  # belongs_to :user_group, optional: true
  has_many :purchase_sale_details
  has_many :purchases
  has_many :sales
  enum user_group: %i[Customer Supplier Both Salesman Own Investor Investment Worker Other LandLord MD-Investment]
  enum status: %i[Active Passive Deleted]
  accepts_nested_attributes_for :contact
  validates_uniqueness_of :code
  validates :credit_limit, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true
  has_paper_trail ignore: [:updated_at, :balance]
  has_many :follow_ups, as: :followable, dependent: :destroy
  has_many :notes, as: :notable, dependent: :destroy
  has_many :contracts, class_name: 'Contract', as: :contractable, dependent: :destroy
  has_many :contracts_as_party_b, class_name: 'Contract', as: :party_b, dependent: :destroy
  has_many :chart_of_account_links, as: :chartable

  has_many :project_investments
  has_many :sys_user_projects
  has_many :projects, through: :sys_user_projects

  accepts_nested_attributes_for :notes, allow_destroy: true
  accepts_nested_attributes_for :follow_ups, allow_destroy: true
  accepts_nested_attributes_for :chart_of_account_links, allow_destroy: true

  # def balance
    # balance=(LedgerBook.where(sys_user_id: id).present? ? LedgerBook.where(sys_user_id: id).last.balance : self.opening_balance).to_i
  # end

  # balance is nullable and some tenants carry rows where it was never set
  # (balance_change only runs after_create, so anything imported or inserted
  # around it keeps a NULL). Every listing renders `sys_user.balance.abs` and
  # accumulates it into a running total — 24 call sites across the sys_users
  # and pos/sys_users view trees, none of them guarded — so a single NULL row
  # took the whole Customer tab down with NoMethodError on nil. Reading it as
  # 0 keeps those totals correct (a NULL contributes nothing) and leaves the
  # column itself untouched, so a genuinely unset balance is still visibly
  # unset in the database rather than being silently backfilled.
  def balance
    super || 0
  end

  after_create :balance_change, :sys_user_cms_data
  after_update :sys_user_cms_data
  before_save { ntn.downcase! if ntn.present? }

  def balance_change
    self.update(balance: self.opening_balance)
  end

  ransacker :cms_data do
    Arel.sql("sys_users.cms_data")
  end

  def sys_user_cms_data
    return unless cms_data.present?

    data = {}
    cms_data.each do |k, v|
      next data[k] = v if k.eql? 'client_status'

      data[k] = v&.downcase
    end
    update_columns(cms_data: data)
  end

  def get_credit
    return 0 unless self.ledger_books.present?
    self.ledger_books.sum(:credit)
  end
  def get_debit
    return 0 unless self.ledger_books.present?
    self.ledger_books.sum(:debit)
  end
  def get_balance
    self.ledger_books.sum(:credit)-self.ledger_books.sum(:debit)
  end

  def credit_limit_set?
    credit_limit.present? && credit_limit.to_f > 0.0
  end

  def credit_limit_exceeded_message_for(ledger_book)
    return nil unless credit_limit_set?
    return nil if ledger_book.blank?

    lb = ledger_book
    projected = projected_net_after_ledger_entry(lb)
    # Net (credit − debit) must not go below −credit_limit: max “exposure” matches UI headroom
    # (old + credit − debit >= −limit =>  debit <= old + limit + credit).
    floor = -credit_limit.to_f
    return nil if projected >= floor - 1e-6

    format(
      "Balance after this entry would be %<bal>s, which exceeds the credit limit (minimum allowed net balance is %<min>s).",
      bal: format("%.2f", projected),
      min: format("%.2f", floor)
    )
  end

  def projected_net_after_ledger_entry(ledger_book)
    lb = ledger_book
    scope = ledger_books
    scope = scope.where.not(id: lb.id) if lb.persisted?
    opening_balance.to_f +
      scope.sum(Arel.sql("COALESCE(credit,0) - COALESCE(debit,0)")).to_f +
      lb.credit.to_f - lb.debit.to_f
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
    credits = LedgerBook.where(created_at: range)
                    .group("DATE_FORMAT(created_at, '#{format}')")
                    .sum(:credit)

    total = credits.values.sum

    # Calculate comparison
    current_total  = LedgerBook.where(created_at: current_range_for(filter)).sum(:credit)
    previous_total = previous_range_for(filter) ? LedgerBook.where(created_at: previous_range_for(filter)).sum(:credit) : 0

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

    credits = LedgerBook.where(created_at: range)
                    .group("DATE_FORMAT(created_at, '#{format}')")
                    .sum(:credit)

    debits  = LedgerBook.where(created_at: range)
                    .group("DATE_FORMAT(created_at, '#{format}')")
                    .sum(:debit)

    balances = credits.merge(debits) { |_k, c, d| (c || 0) - (d || 0) }
    total = balances.values.sum

    # current vs previous totals
    current_total  = LedgerBook.where(created_at: current_range_for(filter)).sum("credit - debit")
    previous_total = previous_range_for(filter) ? LedgerBook.where(created_at: previous_range_for(filter)).sum("credit - debit") : 0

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

    debits = LedgerBook.where(created_at: range)
                    .group("DATE_FORMAT(created_at, '#{format}')")
                    .sum(:debit)

    total = debits.values.sum

    # current vs previous totals
    current_total  = LedgerBook.where(created_at: current_range_for(filter)).sum(:debit)
    previous_total = previous_range_for(filter) ? LedgerBook.where(created_at: previous_range_for(filter)).sum(:debit) : 0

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

    credits = LedgerBook.where(created_at: range)
                    .group("DATE_FORMAT(created_at, '#{format}')")
                    .sum(:credit)

    debits  = LedgerBook.where(created_at: range)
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
