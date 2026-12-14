class Account < ApplicationRecord
  include CoreSeedFilter
  acts_as_paranoid
  has_many :account
  has_many :payments
  has_one_attached :profile_image
  after_create :new_payment
  belongs_to :account_type, optional: true
  belongs_to :user, optional: true
  belongs_to :chart_of_account, optional: true
  has_paper_trail ignore: [:updated_at, :amount]

  # The system's Sale and Purchase accounts. Every sale-side voucher (sale,
  # sale return, customer damage / settlement) books its bill to Sale, every
  # purchase-side one to Purchase, as the other side of the party's ledger row
  # (VoucherHeader#sync_bill_payment!). Money never moves through them, so they
  # are left out of every account query -- dropdowns, cash totals, Account.first
  # -- unless one asks for them: Account.bill_accounts, or unscope(where: :id).
  # Payments on them are left out of the cash figures with
  # Payment.excluding_bill_accounts.
  SALE_ID     = -1
  PURCHASE_ID = -2
  BILL_ACCOUNTS = { SALE_ID => %w[Sale ACC-SALE], PURCHASE_ID => %w[Purchase ACC-PURCHASE] }.freeze
  BILL_ACCOUNT_IDS = BILL_ACCOUNTS.keys.freeze

  default_scope { where.not(id: BILL_ACCOUNT_IDS) }
  scope :bill_accounts, -> { unscope(where: :id).where(id: BILL_ACCOUNT_IDS) }

  # The Sale or Purchase account, added on first use where a tenant has not got
  # it yet (a tenant built from schema.rb runs no migrations). Written straight
  # to the table: the opening balance payment after_create posts is not wanted.
  def self.bill_account!(id)
    raise ArgumentError, "not a bill account: #{id}" unless BILL_ACCOUNT_IDS.include?(id)

    account = bill_accounts.with_deleted.find_by(id: id)
    if account.nil?
      title, code = BILL_ACCOUNTS[id]
      now = Time.current
      # Tenant schemas differ; the schema cache is per connection.
      present = connection.schema_cache.columns_hash(table_name).keys
      insert({ 'id' => id, 'title' => title, 'code' => code, 'amount' => 0,
               'created_at' => now, 'updated_at' => now }.slice(*present))
      account = bill_accounts.find(id)
    elsif account.deleted?
      account.update_columns(deleted_at: nil)
    end
    account
  end

  def bill_account?
    BILL_ACCOUNT_IDS.include?(id)
  end

  # The balance column: every live payment on the account, credit less debit.
  # Payment refreshes it on create and destroy; a payment changed in place
  # (a voucher's bill edited) has to call this.
  def refresh_amount!
    update_columns(amount: payments.sum(Arel.sql('COALESCE(credit, 0) - COALESCE(debit, 0)')))
  end

  # The running balance each payment carries (payments.amount: the account's
  # balance just after it), in the order the account statement reads it --
  # date, then id -- and then the account's own balance. Only the rows that are
  # off are written, in batches. Summed as decimals, as the columns are.
  def recalculate_running_balances!
    rows = Payment.where(account_id: id).order(:created_at, :id).pluck(:id, :credit, :debit, :amount)
    running = BigDecimal('0')
    changed = rows.filter_map do |payment_id, credit, debit, amount|
      running += credit.to_d - debit.to_d
      [payment_id, running] if amount.nil? || amount.to_d != running
    end
    changed.each_slice(500) do |slice|
      cases = slice.map { |payment_id, value| "WHEN #{payment_id.to_i} THEN #{self.class.connection.quote(value)}" }.join(' ')
      Payment.where(id: slice.map(&:first)).update_all(Arel.sql("amount = CASE id #{cases} END"))
    end
    refresh_amount!
  end

  def new_payment
     amount = self.amount.to_i
     self.amount=0
     self.save!
     self.payments.create(account_id: self.id,credit: amount,comment: "Opening Balance")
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