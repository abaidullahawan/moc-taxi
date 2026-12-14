# frozen_string_literal: true

# Shared behavior for voucher headers (Purchase, Sale).
#
# Pulled out of app/models/purchase_sale_detail.rb so the Purchase and
# Sale models can share associations, nested attributes, callbacks and
# helper methods without duplicating logic.  The kind enum is intentionally
# defined per-model because Purchase and Sale carry different sets.
module VoucherHeader
  extend ActiveSupport::Concern
  # Amounts are DECIMAL in MySQL, Float in Ruby.
  include FloatAmounts

  # Kinds whose amount leaves the account (a debit Payment): buying stock, and
  # refunding a customer's return. Everything else brings money in.
  MONEY_OUT_KINDS = %w[Purchase InWard SaleReturn OutWardReturn].freeze

  included do
    acts_as_paranoid
    # The branch whose stock the lines move (Branch).
    include VoucherBranch
    # Under the user's sales / purchase history limit (HistoryLimits).
    include HistoryDated
    belongs_to :sys_user
    # belongs_to :order is declared by each model: a sale-side voucher names a
    # SaleOrder in order_id, a purchase-side one a PurchaseOrder.
    belongs_to :account
    belongs_to :staff, optional: true

    # What was paid on the voucher, through the account picked on the form. The
    # bill booked to the Sale / Purchase account is #bill_payment, kept out of
    # this so the edit's update_all below never rewrites it.
    has_many :payments, -> { excluding_bill_accounts }, as: :paymentable, dependent: :destroy
    has_one :bill_payment, -> { where(account_id: Account::BILL_ACCOUNT_IDS) },
            class_name: 'Payment', as: :paymentable, dependent: :destroy
    has_many_attached :purchase_sale_images
    has_one :ledger_book, dependent: :destroy

    has_many :salary_details, dependent: :destroy
    has_many :expense_entries, as: :expenseable, dependent: :destroy
    has_many :product_warranties, dependent: :destroy
    has_many :follow_ups, as: :followable, dependent: :destroy
    has_many :links, as: :linkable
    has_many :contacts, as: :contactable, dependent: :destroy

    accepts_nested_attributes_for :expense_entries,
                                  reject_if: :check_expense_rejectable?,
                                  allow_destroy: true
    accepts_nested_attributes_for :product_warranties,
                                  reject_if: :all_blank,
                                  allow_destroy: true
    accepts_nested_attributes_for :links,
                                  reject_if: :all_blank,
                                  allow_destroy: true
    accepts_nested_attributes_for :follow_ups, allow_destroy: true
    accepts_nested_attributes_for :contacts, allow_destroy: true
    accepts_nested_attributes_for :sys_user

    enum status: %i[Clear Order UnClear]
    enum with_gst: %i[false true]

    enum deposit_type: {
      'Monthly Installment': 'Monthly Installment',
      'Six Month Installment': 'Six Month Installment',
      Token: 'Token',
      Bayana: 'Bayana',
      Development_charges: 'Development_charges',
      Possession: 'Possession',
      Transfer_fee: 'Transfer_fee',
      File_charges: 'File_charges',
      'Digging Amount': 'Digging Amount',
      'Down Payment': 'Down Payment',
      'At Grey Structure': 'At Grey Structure',
      'Plot Allotment': 'Plot Allotment'
    }, _prefix: true

    has_paper_trail ignore: [:updated_at]

    after_create :modify_account_balance
    after_update :update_account_balance
    after_destroy :delete_account_balance
    before_create :generate_guid
  end

  # Reject empty nested line items (used by accepts_nested_attributes_for in
  # Purchase / Sale where the items association is concrete).
  def check_rejectable?(attributes)
    attributes['product_id'].blank? && attributes['item_id'].blank?
  end

  def check_expense_rejectable?(attributes)
    attributes['amount'].blank? &&
      attributes['expense_type_id'].blank? &&
      attributes['account_id'].blank?
  end

  # Override hooks.  Purchase / Sale provide their own behavior via their
  # `purchase_kind?` / `sale_kind?` predicate which is implemented as a
  # class-level question (see #voucher_side).
  def modify_account_balance
    if PosSetting&.first&.extra_settings&.try(:[], 'taxi').present?
      links.create(qrcode: PosSetting.first.website.to_s + "/taxi/purchase_sale_details/" + id.to_s + "?receivable=" + PosSetting.first.company_mask.to_s + "&pdf=true")
    end
    return unless books_cash_payment?

    comment = "#{kind.to_s.capitalize} Voucher #{code_or_number} || #{created_at.strftime('%d/%b/%y at %I:%M%p')}"
    case kind.to_s
    when *MONEY_OUT_KINDS
      payments.create(account_id: account_id, debit: amount.to_f, comment: comment)
    when 'OutWard'
      payments.create(account_id: account_id, credit: amount.to_f, comment: comment)
    else
      payments.create(account_id: account_id, credit: amount.to_f, comment: comment)
    end
  end

  def update_account_balance
    label = MONEY_OUT_KINDS.include?(kind.to_s) ? 'Edit Purchase Voucher' : 'Edit Sale Voucher'
    sync_cash_payment("#{label} #{code_or_number}  ||  #{updated_at.strftime('%d/%b/%y at %I:%M%p')}")

    sync_ledger_book
  end

  # What was paid now goes to the form's account (#payments) only when there
  # is one and something was paid. A voucher on credit used to get a payment
  # of 0 there, listed among the payments with both sides empty.
  def books_cash_payment?
    account_id? && amount.to_f.nonzero? && !PosSetting.last&.sys_type.eql?('Dealer')
  end

  # After an edit the paid amount's payment follows the voucher: written when
  # one is entered on a voucher that had none, rewritten in place, or taken
  # away when it goes back to 0 or the account is cleared. Taken away for good
  # (really_destroy!, which still leaves its paper trail version): a restore
  # would otherwise bring an archived copy back with the old amount.
  def sync_cash_payment(comment)
    unless books_cash_payment?
      removed = payments.to_a
      return if removed.empty?

      removed.each(&:really_destroy!)
      payments.reset
      Account.where(id: removed.map(&:account_id).uniq).find_each(&:refresh_amount!)
      return
    end

    attributes = { account_id: account_id, cash_side => amount.to_f, comment: comment }
    payments.exists? ? payments.update_all(attributes) : payments.create(attributes)
  end

  # The bill payment went with the voucher (dependent: :destroy); Payment's own
  # refresh runs before its row is gone, so the account is brought up to date
  # here.
  def delete_account_balance
    refresh_bill_account
  end

  # The side of the account the paid amount takes: out (debit) when we pay --
  # a purchase, a refund on a customer's return -- and in (credit) otherwise.
  def cash_side
    MONEY_OUT_KINDS.include?(kind.to_s) ? :debit : :credit
  end

  # ---- Party ledger -------------------------------------------------------
  #
  # A voucher books one entry on its party's ledger: the bill after discount
  # and VAT on one side, the amount paid now on the other. The model's
  # #ledger_bill_on_debit? says which side the bill takes. Create
  # (#post_party_ledger!) and every later save both take the figures from
  # here. They used to work them out separately, and an edit cut the discount
  # to whole units and took off VAT that the create had left in.

  # A new voucher's entry, ported from the LedgerBook.new(...) blocks in the
  # legacy create (VoucherPersistence#build_customer_ledger_book; also
  # Restaurant::BillOrder). `balance` is the running party balance, on the
  # credit - debit basis UserLedgerBookJob uses. Past the party's credit limit
  # the voucher is refused with the ledger's reason (#save_ledger_book!).
  def post_party_ledger!
    party = sys_user || SysUser.first
    return unless party

    debit, credit = ledger_debit_credit
    comment = "Voucher #{code_or_number}  ||  #{created_at.strftime('%d/%m/%Y at %I:%M%p')}"
    entry = build_ledger_book(sys_user_id: party.id, debit: debit, credit: credit,
                              balance: party.balance.to_f + credit - debit, comment: comment,
                              account_id: account_id)
    save_ledger_book!(entry)
  end

  def ledger_bill
    total_bill.to_f - discount_price.to_f - vat.to_f
  end

  # [debit, credit] of the party ledger entry.
  def ledger_debit_credit
    ledger_bill_on_debit? ? [ledger_bill, amount.to_f] : [amount.to_f, ledger_bill]
  end

  # Saves the voucher's ledger entry. When the ledger refuses it (the party
  # would go past its credit limit), the voucher's own save fails too and shows
  # the ledger's reason, so a voucher never disagrees with its entry. An edit
  # used to save the voucher and silently keep the old ledger figures.
  def save_ledger_book!(entry)
    if entry.save
      sync_bill_payment!
      return
    end

    entry.errors.full_messages.each { |message| errors.add(:base, message) }
    raise ActiveRecord::RecordInvalid, self
  end

  # After an edit: the entry follows the voucher's party, figures and account.
  # The bill payment is checked even when the entry did not change, so a
  # voucher saved before it existed gets one on its next save.
  def sync_ledger_book
    return sync_bill_payment! unless ledger_book

    debit, credit = ledger_debit_credit
    ledger_book.assign_attributes(sys_user_id: sys_user_id, debit: debit, credit: credit, account_id: account_id)
    ledger_book.changed? ? save_ledger_book!(ledger_book) : sync_bill_payment!
  end

  # ---- Sale / Purchase account ---------------------------------------------
  #
  # The bill (#ledger_bill) is also booked to the Sale or Purchase account
  # (Account::BILL_ACCOUNTS), on the other side from the party's ledger row: a
  # bill the party owes (ledger debit) is a credit to Sale, one we owe the
  # party (ledger credit) a debit to Purchase, and a return reverses it. It is
  # there while the voucher has its ledger row, and follows every save of it
  # (#save_ledger_book!). What was paid stays on the form's account (#payments).

  def bill_account_id
    self.class.name.start_with?('Sale') ? Account::SALE_ID : Account::PURCHASE_ID
  end

  def bill_payment_side
    ledger_bill_on_debit? ? :credit : :debit
  end

  def sync_bill_payment!
    bill    = ledger_bill.round(5)
    payment = bill_payment
    if ledger_book.nil? || bill.zero?
      return unless payment

      payment.destroy!
      refresh_bill_account(payment.account_id)
      return
    end

    account = Account.bill_account!(bill_account_id)
    payment ||= Payment.new(paymentable: self)
    previous = payment.account_id
    side = bill_payment_side
    payment.assign_attributes(
      account_id: account.id,
      debit: (bill if side == :debit), credit: (bill if side == :credit),
      comment: "#{kind.to_s.titleize} Voucher #{code_or_number} bill || #{created_at.strftime('%d/%b/%y at %I:%M%p')}"
    )
    return unless payment.changed?

    created = payment.new_record?
    payment.save!
    association(:bill_payment).target = payment
    # A new payment refreshes its account itself (Payment#modify_account_balance).
    refresh_bill_account(*[previous, account.id].uniq) unless created
  end

  # Brings the Sale / Purchase account's balance up to date (archive, restore,
  # an edited bill), the voucher's own one unless others are named.
  def refresh_bill_account(*ids)
    ids = [bill_account_id] if ids.empty?
    Account.bill_accounts.where(id: ids.compact).find_each(&:refresh_amount!)
  end

  # ---- Helpers ported from PurchaseSaleDetail ---------------------------

  # The two names the legacy invoice templates (pos/purchase_sale_details/
  # _order_show*) read, so a split voucher prints on the same invoice.
  def purchase_sale_items
    line_items
  end

  def transaction_type
    kind.to_s
  end

  def staff_full_name
    staff.full_name if staff.present?
  end

  def generate_guid
    self.guid = SecureRandom.hex(6)
    generate_guid if self.class.exists?(guid: guid)
  end

  def line_items
    # Subclasses define this.  Purchase => purchase_items, Sale => sale_items.
    raise NotImplementedError, "#{self.class} must implement #line_items"
  end

  def purchase_item_per_cost
    if line_items.present?
      avg_carriage_loading = 0
      first_line = line_items.first
      quantity = first_line.remaining_quantity.to_f
      cost_price = first_line.cost_price.to_f
      expenses = expense_entries.sum(:amount)
      if carriage.to_f > 0 || loading.to_f > 0 || expenses > 0
        avg_carriage_loading = (expenses + carriage.to_f + loading.to_f) / first_line.remaining_quantity
      end
      [(cost_price + avg_carriage_loading).round(2), quantity]
    else
      [0, 0]
    end
  end

  def purchase_item_quantity
    line_items.present? ? line_items.first.quantity.to_f : 0
  end

  def purchase_item_measurement_quantity
    return 1 unless line_items.present?

    first_line = line_items.first
    return 0.1 unless first_line.item.present?

    first_line.item.measurement_quantity.to_f
  end

  def purchase_sale_items_quantities
    line_items.present? ? line_items.sum(:quantity) : 0
  end

  # A line with neither a product nor an item (an order's transfer fee) has no
  # name to list, and is left out rather than listed as nil.
  def purchase_sale_items_names_and_quantity
    return 0 unless line_items.present?

    line_items.filter_map do |item|
      if item.product_id.present?
        [item&.product&.title, item.quantity, item.sale_price, item.total_sale_price,
         item.expiry_date, item.cost_price, item.total_cost_price, item.extra_expence,
         item&.product&.item_type&.title, item.purchase_sale_type, item.gst_amount,
         item&.product&.marla, item&.product&.square_feet]
      elsif item.item_id.present?
        [item&.item&.title, item.quantity, item.sale_price, item.total_sale_price,
         item.expiry_date, item.cost_price, item.total_cost_price, item.extra_expence,
         item&.item&.item_type&.title, item.purchase_sale_type, item.gst_amount]
      end
    end
  end
end
