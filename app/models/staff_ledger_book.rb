class StaffLedgerBook < ApplicationRecord
  acts_as_paranoid
  # Entries made on the staff ledger form; both rows of a transfer carry the
  # one code.
  include VoucherCode
  voucher_code :on_request
  belongs_to :staff, optional: true
  belongs_to :salary, optional: true
  belongs_to :salary_detail, optional: true
  belongs_to :account, optional: true
  has_many_attached :images
  belongs_to :transfer_entry, class_name: "StaffLedgerBook", optional: true, foreign_key: "transfer_entry_id"
  has_one :inverse_transfer_entry, class_name: "StaffLedgerBook", foreign_key: "transfer_entry_id", dependent: nil
  has_one :payment, as: :paymentable, dependent: :destroy

  # A transfer between two staff members is two entries, the TO staff's
  # credit and the FROM staff's debit, each pointing at the other
  # (V2::Zerobase::StaffLedgerBooksController#create).
  def part_of_transfer?
    transfer_entry_id.present?
  end

  def transfer_counterpart
    transfer_entry || inverse_transfer_entry
  end

  has_many :follow_ups, as: :followable, dependent: :destroy
  accepts_nested_attributes_for :follow_ups, allow_destroy: true, reject_if: :all_blank
  before_create :modify_account_balance
  before_update :update_account_balance

  after_commit :sys_user_balance_change, on: %i[create update destroy]
  after_create :sms_on_create

  has_paper_trail ignore: [:updated_at,:balance]

  validate :staff_credit_limit_not_exceeded
  validate :transfer_parties_differ


  # Foreign keys that mean "this line backs a salary document". The salary posts
  # the account payment itself (Salary and SalaryDetail both have their own
  # payments), and raises the ledger line with no account at all -- see
  # Salary#create_total_balance. So a line carrying one of these is not expected
  # to name an account or to carry a payment of its own.
  DOCUMENT_FOREIGN_KEYS = %i[salary_id salary_detail_id].freeze

  # Lines that move a balance. "max_*" threshold rows are parked and ignored by
  # the running balance, so they are ignored by the Trial Balance too.
  scope :balance_affecting, -> { where(max_credit: nil, max_debit: nil) }
  # Lines entered by hand rather than raised by a salary.
  scope :standalone, -> { where(DOCUMENT_FOREIGN_KEYS.index_with(nil)) }
  # SQL mirrors of #posts_own_account_payment? and #expects_account?, kept
  # beside them so the pair cannot drift. The Trial Balance report uses the
  # scopes to pick the rows it is allowed to judge.
  scope :posts_own_account_payment, -> { standalone.where.not(account_id: nil) }
  scope :missing_account, -> { standalone.where(account_id: nil) }

  def standalone?
    DOCUMENT_FOREIGN_KEYS.all? { |foreign_key| self[foreign_key].blank? }
  end

  # A hand-entered staff line posts its own account payment as soon as it names
  # an account -- see the guard in #modify_account_balance. A salary-backed line
  # is settled by the salary, so a missing payment on it is not a fault.
  def posts_own_account_payment?
    account_id? && standalone?
  end

  # A hand-entered line has to name the account it hits; a salary-backed line
  # takes its account from the salary, so a blank one is not a fault there.
  def expects_account?
    standalone?
  end

  def sys_user_balance_change
    return unless staff

    balance = (staff.staff_ledger_books.sum(:credit).to_f - staff.staff_ledger_books.sum(:debit).to_f)
    staff.update(balance: balance)
    # StaffLedgerAdjustmentJob.perform_later(Current.user&.superAdmin&.company_type, staff_id)
  end

  def sms_on_create
    return unless staff

    to = staff.phone
    @pos_setting = PosSetting.last
    return unless to.present? && @pos_setting.is_sms.present?

    msg = ''
    # A company can switch SMS on without saving any templates: sms_templates
    # is then nil, and reading the header off it crashed every Pay Loan /
    # Advance / Salary (this runs inside their save, so nothing was saved).
    sms_templates = @pos_setting.sms_templates.presence || {}
    msg += sms_templates['staff_new_ledger_credit'].to_s if credit.to_f.positive? && sms_templates['staff_new_ledger_credit'].present?
    msg += sms_templates['staff_new_ledger_debit'].to_s if debit.to_f.positive? && sms_templates['staff_new_ledger_debit'].present?

    msg = sms_templates['sms_header'].to_s + msg.to_s + sms_templates['sms_footer'].to_s
    sms_user = @pos_setting.sms_user
    sms_pass = @pos_setting.sms_pass
    sms_mask = @pos_setting.sms_mask
    msg = ERB::Util.url_encode(msg)
    request = "http://my.ezeee.pk/sendsms_url.html?Username=#{sms_user}&Password=#{sms_pass}&From=#{ERB::Util.url_encode(sms_mask)}&To=#{to}&Message=#{msg}"
    begin
      response = HTTParty.get(request)
      SmsLog.create(sms_from: sms_mask, sms_to: to, msg: msg, sms_by: 'Admin', response: response.body)
    rescue StandardError => e
      # A failed SMS must not roll back the payment it reports.
      Rails.logger.warn("[StaffLedgerBook#sms_on_create] SMS not sent: #{e.class}: #{e.message}")
    end
  end

  def modify_account_balance
    return unless account_id

    build_payment(account_id: account_id, debit: debit.to_f, credit: credit.to_f, comment: 'Supplier/Both Payment')
  end

  def update_account_balance
    return unless account_id

    payment.update(account_id: account_id, debit: debit.to_f,
                        credit: credit.to_f, comment: 'Supplier/Both Edited Payment')
    balance = (account.payments.sum(:credit) - account.payments.sum(:debit))
    account.update(amount: balance)
  end

  # A transfer moves money between two staff members, so they must be two.
  #
  # On the transfer form `status` carries the FROM staff id and `staff_id` the
  # TO staff id (see StaffLedgerBooksController#transfer_params). Nothing
  # stopped the same person being picked in both selects, which wrote a pair of
  # ledger rows that cancel out — the balance is unchanged and the ledger gains
  # two entries explaining nothing.
  #
  # Scoped to transfers only: `status` is an ordinary column on every other
  # kind of ledger row, where it has nothing to do with a second party, so this
  # only runs when both sides are present and the record is being built by the
  # transfer form.
  def transfer_parties_differ
    return if status.blank? || staff_id.blank?
    return unless status.to_s == staff_id.to_s

    errors.add(:staff_id, 'must be a different staff member than the one being transferred from')
  end

  def staff_credit_limit_not_exceeded  
    return unless staff
    return unless staff.credit_limit_set?

    msg = staff.credit_limit_exceeded_message_for(self)
    errors.add(:base, msg) if msg.present?
  end

  def self.recalculate_running_balances_for_staff!(staff_id)
    staff_id = staff_id.to_i
    return if staff_id <= 0

    staff = Staff.find_by(id: staff_id)
    return unless staff

    # Keep ordering stable for running balance.
    relation = where(staff_id: staff_id).order(created_at: :asc, id: :asc)

    running = 0.0
    relation.each do |lb|
      # "max_*" rows should not affect balances.
      if lb.max_credit.blank? && lb.max_debit.blank?
        running += lb.credit.to_f - lb.debit.to_f
        lb.update_columns(balance: running) if (lb.balance.to_f - running).abs > 0.000001
      end
    end

    staff.update_columns(balance: running) if (staff.balance.to_f - running).abs > 0.000001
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
