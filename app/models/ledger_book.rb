class LedgerBook < ApplicationRecord
  include VoucherLinked
  # Entries made on the ledger form; both rows of a transfer carry the one code.
  include VoucherCode
  voucher_code :on_request

  acts_as_paranoid
  belongs_to :sys_user
  belongs_to :purchase_sale_detail, optional: true
  belongs_to :purchase, optional: true
  belongs_to :sale, optional: true
  # "Add Deposit" on a split sales invoice: a further payment towards that Sale.
  # Not :sale above, which is the invoice's own ledger row (Sale#ledger_book).
  belongs_to :deposit_sale, class_name: 'Sale', foreign_key: :sale_deposit_id, optional: true
  # "Add payment" on a purchase: a further payment to the supplier towards it.
  belongs_to :deposit_purchase, class_name: 'Purchase', foreign_key: :purchase_deposit_id, optional: true
  # "Add payment" on a return: the customer paid back / the supplier paying back.
  belongs_to :deposit_sale_return, class_name: 'SaleReturn', foreign_key: :sale_return_deposit_id, optional: true
  belongs_to :deposit_purchase_return, class_name: 'PurchaseReturn', foreign_key: :purchase_return_deposit_id,
                                       optional: true
  # "Add payment" on a Damage / Settlement: cash refunded / paid back later.
  belongs_to :deposit_settlement, class_name: 'Settlement', foreign_key: :settlement_deposit_id, optional: true
  belongs_to :sale_return, optional: true
  belongs_to :purchase_return, optional: true
  belongs_to :settlement, optional: true
  belongs_to :account, optional: true
  has_many :payments, as: :paymentable, dependent: :destroy
  # The order this row books the advance of: a sale or a purchase order since
  # the order split (OrderHeader#book_advance_in_ledger!); the legacy order_id
  # stays on older rows.
  belongs_to :sale_order, optional: true
  belongs_to :purchase_order, optional: true
  belongs_to :legacy_order, class_name: 'Order', foreign_key: :order_id, optional: true
  belongs_to :order_inward, optional: true
  belongs_to :order_outward, optional: true
  belongs_to :cold_storage_inward, optional: true
  belongs_to :cold_storage_outward, optional: true
  after_save :recalculate_moved_parties, if: -> { sys_user_id_before_last_save.present? && saved_change_to_sys_user_id? }
  after_commit :sys_user_balance_change, on: %i[create update destroy]
  has_many_attached :images
  has_paper_trail ignore: %i[updated_at balance]
  belongs_to :transfer_entry, class_name: "LedgerBook", optional: true
  has_one :inverse_transfer_entry, class_name: "LedgerBook", foreign_key: "transfer_entry_id"

  # A transfer between two parties is two entries, the TO party's credit and
  # the FROM party's debit, each pointing at the other
  # (V2::Zerobase::LedgerBooksController#create).
  def part_of_transfer?
    transfer_entry_id.present?
  end

  def transfer_counterpart
    transfer_entry || inverse_transfer_entry
  end

  has_many :follow_ups, as: :followable, dependent: :destroy
  accepts_nested_attributes_for :follow_ups, allow_destroy: true, reject_if: :all_blank

  validate :sys_user_credit_limit_not_exceeded

  # Foreign keys that mean "this line backs a document". The document posts the
  # account payment, so a line carrying one of these must not post its own.
  DOCUMENT_FOREIGN_KEYS = %i[purchase_sale_detail_id order_inward_id order_outward_id
                             cold_storage_inward_id cold_storage_outward_id
                             purchase_id sale_id sale_return_id purchase_return_id].freeze

  # Lines that move a balance. "max_*" threshold rows are parked and ignored by
  # the running balance, so they are ignored by the Trial Balance too.
  scope :balance_affecting, -> { where(max_credit: nil, max_debit: nil) }
  # Lines entered by hand rather than raised by a document.
  scope :standalone, -> { where(DOCUMENT_FOREIGN_KEYS.index_with(nil)) }
  # SQL mirrors of #posts_own_account_payment? and #expects_account?, kept
  # beside them so the pair cannot drift. The Trial Balance report uses the
  # scopes to pick the rows it is allowed to judge.
  scope :posts_own_account_payment, lambda {
    standalone.where.not(account_id: nil).where.not(sys_user_id: nil)
  }
  scope :missing_account, -> { standalone.where(account_id: nil).where.not(sys_user_id: nil) }
  ORDER_KEYS = %w[order_id sale_order_id purchase_order_id].freeze

  # Rows entered by hand: booked by no voucher (legacy or split) and no order's
  # advance. Deposits ("Add Deposit") are entered by hand too, so they count.
  def self.outside_vouchers_and_orders
    present = connection.schema_cache.columns_hash(table_name).keys
    outside_vouchers.where((ORDER_KEYS & present).index_with(nil))
  end

  # The other documents whose own forms write a ledger row, comment and all: a
  # voucher's deposit ("Payment for purchase #12 || ...") and the cold-storage
  # inwards / outwards.
  DOCUMENT_KEYS = %w[sale_deposit_id purchase_deposit_id sale_return_deposit_id
                     purchase_return_deposit_id settlement_deposit_id
                     order_inward_id order_outward_id cold_storage_inward_id cold_storage_outward_id].freeze

  # Rows typed on the ledger form itself (or its transfer), whose comments that
  # form offers again as chips (CommentHistoryHelper).
  def self.typed_on_ledger_form
    present = connection.schema_cache.columns_hash(table_name).keys
    outside_vouchers_and_orders.where((DOCUMENT_KEYS & present).index_with(nil))
  end

  # Running balances walk the entries by date (then id) when the tenant's
  # "ledger date adjusted" setting is on, else by id alone. The ledger list
  # sorts the same way, so each row's balance follows the row below it.
  def self.balances_by_date?
    PosSetting.last&.extra_settings&.try(:[], 'ledger_date_adjusted').present?
  end

  # Recompute stored balance on each normal line (non–max-threshold rows) and SysUser#balance.
  # Reads plain values and writes only the rows that changed, in batches:
  # UserLedgerBookJob runs this after every voucher, and the walk-in customer
  # has tens of thousands of entries.
  def self.recalculate_running_balances_for_sys_user!(sys_user_id)
    sys_user_id = sys_user_id.to_i
    return if sys_user_id <= 0

    user = SysUser.find_by(id: sys_user_id)
    return unless user

    use_created_at = balances_by_date?
    rows = where(sys_user_id: sys_user_id)
           .order(use_created_at ? { created_at: :asc, id: :asc } : { id: :asc })
           .pluck(:id, :credit, :debit, :balance, :max_credit, :max_debit)

    running = user.opening_balance.to_f
    changed = rows.filter_map do |id, credit, debit, balance, max_credit, max_debit|
      running += credit.to_f - debit.to_f
      next if max_credit.present? || max_debit.present?

      [id, running] if (balance.to_f - running).abs > 0.000001
    end
    changed.each_slice(500) do |slice|
      cases = slice.map { |id, value| "WHEN #{id.to_i} THEN #{connection.quote(value)}" }.join(' ')
      where(id: slice.map(&:first)).update_all(Arel.sql("balance = CASE id #{cases} END"))
    end

    refresh_party_balances(sys_user_id)
  end

  # The party's balance just after this entry: what a reprinted invoice must
  # show, not the party's balance today. Summed from the ledger in the order
  # recalculate_running_balances_for_sys_user! walks it, rather than read from
  # the stored column, which waits on UserLedgerBookJob and is not kept on
  # the max-threshold rows.
  def running_balance
    party = sys_user
    return nil unless party && id

    upto = self.class.where(sys_user_id: sys_user_id)
    upto = if self.class.balances_by_date?
             upto.where('ledger_books.created_at < :at OR (ledger_books.created_at = :at AND ledger_books.id <= :id)',
                        at: created_at, id: id)
           else
             upto.where('ledger_books.id <= ?', id)
           end
    party.opening_balance.to_f + upto.sum(Arel.sql('COALESCE(credit,0) - COALESCE(debit,0)')).to_f
  end

  # Each party's balance: opening balance plus every live entry. Written
  # straight to the column: it is derived, and a party that fails its own
  # validations (a duplicate code) must still get it -- an update would
  # silently leave it as it was.
  def self.refresh_party_balances(*sys_user_ids)
    SysUser.where(id: sys_user_ids.flatten.compact.uniq).find_each do |user|
      net = user.opening_balance.to_f +
            where(sys_user_id: user.id).sum(Arel.sql('COALESCE(credit,0) - COALESCE(debit,0)')).to_f
      user.update_columns(balance: net) if (user.balance.to_f - net).abs > 0.000001
    end
  end

  def standalone?
    DOCUMENT_FOREIGN_KEYS.all? { |foreign_key| self[foreign_key].blank? }
  end

  # A ledger line that belongs to a document must not post its own account
  # payment -- the document already did. Inward/outward documents now link
  # through their own foreign keys, so they need the same exemption.
  def posts_own_account_payment?
    account_id? && sys_user_id? && standalone?
  end

  # A hand-entered line has to name the account it hits; a document-backed line
  # takes its account from the document, so a blank one is not a fault there.
  def expects_account?
    standalone? && sys_user_id?
  end

  # The amount of an "Add Deposit" / "Add payment" row. It carries the payment
  # on one side only (#deposit_ledger_side), so read whichever side that is.
  def order
    sale_order || purchase_order || legacy_order
  end

  def deposit_amount
    credit.to_f.positive? ? credit.to_f : debit.to_f
  end

  # What the ledger list PDF (pdf_templates ledger_books/index) prints in a
  # row's Comment cell besides the comment: the document the entry was raised
  # against and its lines, as the v1 ledger PDF (ledger_books/_index.pdf) did.
  # Plain values, since the template renders from JSON. Rates are the stored
  # ones; the template applies the batha sale-rate display.
  def pdf_details
    if (doc = order)
      {
        'kind' => 'order',
        'source' => doc.sale_side? ? 'Sale Order' : 'Purchase Order',
        'sale' => doc.sale_side?,
        'lines' => doc.order_items.map do |line|
          rate = doc.sale_side? ? line.sale_price : line.cost_price
          pdf_line(line, rate, doc.sale_side? ? line.total_sale_price : line.total_cost_price)
        end,
        'total' => doc.total_bill.to_f
      }
    elsif (doc = voucher)
      purchase_side = doc.transaction_type.to_s.start_with?('Purchase')
      lines = doc.purchase_sale_items.to_a
      {
        'kind' => 'voucher',
        'source' => { 'Sale' => 'Delivery', 'Purchase' => 'Purchase' }[doc.transaction_type.to_s] ||
                    doc.transaction_type.to_s.titleize,
        'sale' => !purchase_side,
        'lines' => lines.map do |line|
          rate = purchase_side ? line.cost_price : line.sale_price
          pdf_line(line, rate, line.quantity.to_f * rate.to_f)
        end,
        'carriage_loading' => doc.try(:carriage).to_f + doc.try(:loading).to_f,
        'gst' => (lines.sum { |line| line.try(:gst_amount).to_f } if doc.try(:with_gst).present?),
        'po_no' => doc.try(:bill_no).presence
      }
    else
      { 'kind' => 'entry', 'source' => 'Ledger Book', 'lines' => [] }
    end
  end

  # The account payment behind this entry, as the v1 list's "ID/P" link found
  # it: the one its voucher or order posted, or for an entry made on its own,
  # the one it posted itself. The latest, as v1 took. Looked up by owner rather
  # than through #payments, which the order models do not define. Nil when no
  # payment was posted (no account on the entry, or its document is gone).
  def linked_payment_id
    Payment.excluding_bill_accounts.where(paymentable: voucher || order || self).maximum(:id)
  end

  def modify_account_balance
    return unless posts_own_account_payment?

    payments.create(account_id: account_id, debit: debit.to_f,
                    credit: credit.to_f, comment: 'User LedgerBook Payment')
  end

  def update_account_balance
    return unless posts_own_account_payment?

    payments.update_all(account_id: account_id, debit: debit.to_f,
                        credit: credit.to_f, comment: 'User LedgerBook Updated Payment')
    balance = (account.payments.sum(:credit) - account.payments.sum(:debit))
    account.update(amount: balance)
  end

  # An entry moved to another party -- a voucher or order edited from supplier
  # A to supplier B -- kept A's running balance, so B's ledger showed A's
  # balance on it, and the entries after it on both sides were off by its
  # amount until the balance jobs ran. Both parties are walked again here,
  # inside the same save.
  def recalculate_moved_parties
    [sys_user_id_before_last_save, sys_user_id].each do |id|
      self.class.recalculate_running_balances_for_sys_user!(id)
    end
  end

  # The party's balance, and the previous party's when an edit moved the entry
  # to another one (that one used to keep it until something else touched it).
  def sys_user_balance_change
    ids = [sys_user_id]
    ids << sys_user_id_before_last_save if saved_change_to_sys_user_id?
    self.class.refresh_party_balances(ids)
    # UserLedgerAdjustmentJob.perform_later(Current.user&.superAdmin&.company_type, sys_user_id)
  end

  # Only a new entry, a move to another party, or an edit that takes more off
  # the party's balance can be refused. Re-saving an entry unchanged -- or
  # lowering a bill -- for a party already past its limit was refused too, which
  # made voucher edits and the balance job fail for that party.
  def sys_user_credit_limit_not_exceeded
    return unless sys_user
    return unless sys_user.credit_limit_set?
    return if persisted? && !sys_user_id_changed? &&
              credit.to_f - debit.to_f >= credit_in_database.to_f - debit_in_database.to_f - 1e-6

    msg = sys_user.credit_limit_exceeded_message_for(self)
    errors.add(:base, msg) if msg.present?
  end

  def pdf_line(line, rate, total)
    { 'name' => line.product&.title || line.item&.title, 'qty' => line.quantity.to_f,
      'rate' => rate.to_f, 'total' => total.to_f }
  end
  private :pdf_line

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
