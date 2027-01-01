class Staff < ApplicationRecord
  # has_paper_trail ignore: [:updated_at] only: [:monthly_salary]
  acts_as_paranoid
  enum gender: %i[male female]
  enum staff_type: %i[active panding staff_deleted]
  scope :with_active, -> { where(staff_type: :active) }
  belongs_to :department, optional: true
  has_one_attached :profile_image
  has_many :staff_raw_products
  has_many :salary_details
  has_many :salaries
  has_many :salary_calculations, dependent: :destroy
  has_many :staff_ledger_books
  has_many :pathera_salary_details, class_name: "SalaryDetail", foreign_key: "staff_pathera_id"
  has_many :deals
  validates_uniqueness_of :code
  validates :credit_limit, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true
  accepts_nested_attributes_for :staff_raw_products,reject_if: :all_blank, allow_destroy: true
  has_paper_trail ignore: [:updated_at, :balance]
  has_one :contact, as: :contactable, dependent: :destroy
  accepts_nested_attributes_for :contact
  has_many :daily_attendances, dependent: :destroy
  has_many :chart_of_account_links, as: :chartable
  has_many :contracts, class_name: 'Contract', as: :contractable, dependent: :destroy
  has_many :contracts_as_party_b, class_name: 'Contract', as: :party_b, dependent: :destroy
  accepts_nested_attributes_for :chart_of_account_links, allow_destroy: true


  def full_name
    self.name.to_s+' '+self.father.to_s
  end

  def coded_full_name
    self.code.to_s+' '+self.name.to_s+' '+self.father.to_s
  end

  def staff_raw_products_titles
    products=self.staff_raw_products.pluck(:raw_product_id).uniq
    RawProduct.where(id:products).pluck(:title)
  end
  def staff_salary_or_wage
    return self.monthly_salary if self.monthly_salary.present?
    return self.wage_rate if self.wage_rate.present?
  end

  def self.pather_active_staff
    Staff.where(department_id:Department.first,staff_type: :active)
  end
  def self.loader_active_staff
    Staff.where(department_id:Department.fourth,staff_type: :active)
  end

  # Active staff in a department whose title is Driver / Drivers (Umrah taxi).
  def self.driver_active_staff
    dept_ids = driver_department_ids
    return none if dept_ids.empty?

    with_active.where(department_id: dept_ids).order(:name)
  end

  def self.driver_department_ids
    Department.where('LOWER(TRIM(title)) IN (?)', %w[driver drivers drive]).pluck(:id)
  end
  def self.active_staff(department)
    Staff.where(department_id:department,staff_type: :active)
  end
  def self.pather_pending_staff
    Staff.where(department_id:Department.first,staff_type: :panding)
  end
  def self.pather_deleted_staff
    Staff.where(department_id:Department.first,staff_type: :deleted)
  end
  def self.pather_staff
    Staff.where(department_id:2)
  end
  def get_credit
    self.staff_ledger_books.sum(:credit)
  end
  def get_debit
    self.staff_ledger_books.sum(:debit)
  end
  def get_balance
    self.staff_ledger_books.sum(:credit)-self.staff_ledger_books.sum(:debit)
  end


  def credit_limit_set?
    credit_limit.present? && credit_limit.to_f > 0.0
  end

  def credit_limit_exceeded_message_for(staff_ledger_book)
    return nil unless credit_limit_set?
    return nil if staff_ledger_book.blank?

    lb = staff_ledger_book
    projected = projected_net_after_ledger_entry(lb)
    floor = -credit_limit.to_f
    return nil if projected >= floor - 1e-6

    format(
      "Balance after this entry would be %<bal>s, which exceeds the credit limit (minimum allowed net balance is %<min>s).",
      bal: format("%.2f", projected),
      min: format("%.2f", floor)
    )
  end

  def projected_net_after_ledger_entry(staff_ledger_book)
    lb = staff_ledger_book
    scope = staff_ledger_books
    scope = scope.where.not(id: lb.id) if lb.persisted?
    balance.to_f +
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
    credits = StaffLedgerBook.where(created_at: range)
                    .group("DATE_FORMAT(created_at, '#{format}')")
                    .sum(:credit)

    total = credits.values.sum

    # Calculate comparison
    current_total  = StaffLedgerBook.where(created_at: current_range_for(filter)).sum(:credit)
    previous_total = previous_range_for(filter) ? StaffLedgerBook.where(created_at: previous_range_for(filter)).sum(:credit) : 0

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

    credits = StaffLedgerBook.where(created_at: range)
                    .group("DATE_FORMAT(created_at, '#{format}')")
                    .sum(:credit)

    debits  = StaffLedgerBook.where(created_at: range)
                    .group("DATE_FORMAT(created_at, '#{format}')")
                    .sum(:debit)

    balances = credits.merge(debits) { |_k, c, d| (c || 0) - (d || 0) }
    total = balances.values.sum

    # current vs previous totals
    current_total  = StaffLedgerBook.where(created_at: current_range_for(filter)).sum("credit - debit")
    previous_total = previous_range_for(filter) ? StaffLedgerBook.where(created_at: previous_range_for(filter)).sum("credit - debit") : 0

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

    debits = StaffLedgerBook.where(created_at: range)
                    .group("DATE_FORMAT(created_at, '#{format}')")
                    .sum(:debit)

    total = debits.values.sum

    # current vs previous totals
    current_total  = StaffLedgerBook.where(created_at: current_range_for(filter)).sum(:debit)
    previous_total = previous_range_for(filter) ? StaffLedgerBook.where(created_at: previous_range_for(filter)).sum(:debit) : 0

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

    credits = StaffLedgerBook.where(created_at: range)
                    .group("DATE_FORMAT(created_at, '#{format}')")
                    .sum(:credit)

    debits  = StaffLedgerBook.where(created_at: range)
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
