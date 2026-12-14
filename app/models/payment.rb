class Payment < ApplicationRecord
  acts_as_paranoid
  # Transactions and transfers entered on /payments; both rows of a transfer
  # carry the one code (V2::Zerobase::PaymentsController#create_payment_debit).
  include VoucherCode
  voucher_code :on_request
  belongs_to :paymentable, polymorphic: true, optional: true
  belongs_to :account
  after_create :modify_account_balance
  before_create :before_account_balance
  before_destroy :remove_account_balance
  after_commit :amount_adjustment, on: %i[create update destroy]
  enum confirmable: %i[unconfirm confirmed]
  # Appended, never reordered: the integers are persisted.
  enum transaction_type: %i[LedgerBook StaffLedgerBook Transfer ExpenseEntry Order PurchaseSaleDetail Salary SalaryDetail Investment Expense OrderInward OrderOutward ColdStorageInward ColdStorageOutward Purchase Sale]
  # paymentable_types of the documents a party's ledger is written from, for
  # account totals by source. Invoices and orders are listed under both their
  # split and their legacy names: a legacy row keeps the old name when its
  # document was never copied.
  LEDGER_SOURCE_TYPES = %w[ExpenseEntry LedgerBook Salary SalaryDetail
                           Order SaleOrder PurchaseOrder
                           PurchaseSaleDetail Purchase Sale PurchaseReturn SaleReturn Settlement].freeze

  # Leaves out the bills booked to the Sale and Purchase accounts
  # (Account::BILL_ACCOUNTS): no money moved for them, so they stay out of
  # every cash figure and payment list. Spelled out so a payment with no
  # account still counts (NOT IN alone drops a NULL).
  scope :excluding_bill_accounts, lambda {
    where('payments.account_id IS NULL OR payments.account_id NOT IN (?)', Account::BILL_ACCOUNT_IDS)
  }

  has_many_attached :images
  has_paper_trail ignore: %i[updated_at amount]

  # Account's default scope hides the Sale and Purchase accounts, so a payment
  # on one of them would find no account -- and fail `belongs_to :account`.
  def account
    super || (Account.bill_accounts.find_by(id: account_id) if Account::BILL_ACCOUNT_IDS.include?(account_id))
  end
  belongs_to :transfer, class_name: "Payment", optional: true
  has_one :reverse_transfer, class_name: "Payment", foreign_key: "transfer_id"

  # A transfer between two accounts is two payments, the TO account's credit
  # and the FROM account's debit, each pointing at the other
  # (V2::Zerobase::PaymentsController#create_payment_debit).
  def part_of_transfer?
    transfer_id.present?
  end

  def transfer_counterpart
    transfer || reverse_transfer
  end

  # For the payments list PDF, the "Total Payment History" layout (read as
  # as_json methods, see V2::Zerobase::PaymentsController#prepare_pdf_export).
  def account_title
    account&.title
  end

  # Who the money came from or went to: the party on the invoice or ledger,
  # the staff member, or the expense head. A transfer names the other account
  # in its own comment ("X Received 8300.0 From WS TRADERS"), so it has none.
  def counterparty
    return if paymentable_type.blank?

    source = safe_paymentable
    return if source.blank?

    name = case paymentable_type
           when 'ExpenseEntry' then source.expense_type&.title
           when 'Salary' then source.staff&.full_name
           when 'SalaryDetail', 'StaffLedgerBook' then source.staff&.name
           else source.try(:sys_user)&.name || source.try(:staff)&.name
           end
    name.to_s.squish.presence
  end

  # The payment's comment, then the comment of the document it was raised
  # against ("User LedgerBook Payment ONLINE || 1/3/2026"), as plain text. The
  # "<br>" and "</>" the forms write between parts become " · ".
  def note
    [comment, safe_paymentable.try(:comment)].flat_map { |text| text.to_s.split(%r{\s*(?:<br\s*/?>|</>)\s*}i) }
                                              .map { |part| ActionController::Base.helpers.strip_tags(part).squish }
                                              .compact_blank.join(' · ').presence
  end

  # The purchase or sale the payment settles, as the list PDF's Remarks print it
  # under the note: { 'items' => ["16mm PIPE Qty: 3.0", ...], 'total' => 2780.0 }.
  # nil for any other payment. Reads the bill's lines, a few queries a row.
  def bill_summary
    source = safe_paymentable
    items = if source.respond_to?(:purchase_sale_items_names_and_quantity)
              source.purchase_sale_items_names_and_quantity
            elsif source.respond_to?(:order_items_names_and_quantity)
              source.order_items_names_and_quantity
            end
    return unless items.is_a?(Array)

    lines = items.filter_map { |name, quantity| "#{name} Qty: #{quantity.to_f}" if name.present? }
    { 'items' => lines, 'total' => source.try(:total_bill).to_f }
  end

  has_many :follow_ups, as: :followable, dependent: :destroy
  accepts_nested_attributes_for :follow_ups, allow_destroy: true, reject_if: :all_blank

  def before_account_balance
    self.transaction_type = "Transfer" if self.paymentable_type.blank?
    self.paymentable_type = self.paymentable_type if self.paymentable_type.present?
  end

  def modify_account_balance
    return if max_credit.present? || max_debit.present? || !account_id?

    update_account_balance
    self.amount = account.amount
    save!
  end

  def remove_account_balance
    return unless account_id?

    update_account_balance
  end

  private

  # Rows carry types whose model may be gone; reading one raises NameError
  # (ApplicationHelper#safe_polymorphic does the same for the list).
  def safe_paymentable
    paymentable
  rescue NameError
    nil
  end

  def update_account_balance
    total_balance = account.payments.sum(:credit)-account.payments.sum(:debit)
    account.update(amount: total_balance)
  end

  def amount_adjustment
    # PaymentsAdjustmentJob.perform_later(Current.user&.superAdmin&.company_type, account_id)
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
