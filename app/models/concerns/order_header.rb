# frozen_string_literal: true

# What every order header shares: SaleOrder and PurchaseOrder (the split tables
# the order screens use), and the legacy Order they were copied from
# (OrderSplit::Backfill). Pulled out of app/models/order.rb, the way
# VoucherHeader was pulled out of PurchaseSaleDetail.
#
# The including model declares what differs per table, before including this:
#   has_many :order_items      its line table
#   has_many :property_plans   the booking's payment plans
#   has_one  :ledger_book      the advance's party ledger row
# and answers .delivery_models: the invoice tables that deliver against it,
# each linking the order through its own order_id.
module OrderHeader
  extend ActiveSupport::Concern
  # Amounts are DECIMAL in MySQL, Float in Ruby.
  include FloatAmounts

  # Floats, so "settled" is a tolerance rather than = 0 — the same 0.01 the
  # Outstanding tile uses to decide whether to read "Fully settled".
  SETTLEMENT_EPSILON = 0.01

  included do
    # The branch the order is for; its deliveries default to it (Branch).
    include VoucherBranch
    # Under the user's sales / purchase history limit (HistoryLimits).
    include HistoryDated
    belongs_to :sys_user
    belongs_to :account
    has_many_attached :order_images
    has_many :links, as: :linkable
    accepts_nested_attributes_for :links, reject_if: :all_blank, allow_destroy: true
    enum status: %i[Clear Order UnClear UnPrint Printed Cancel Pending]
    # q[status_eq]=Cancel (the sidebar's Cancel Orders) names the status;
    # status is an integer column and ransack cast "Cancel" to 0, so that list
    # showed the Clear orders. The name is mapped to its number; a number is
    # passed through.
    order_class = self
    ransacker :status, formatter: ->(value) { order_class.statuses.fetch(value.to_s, value) } do |parent|
      parent.table[:status]
    end
    has_many :payment, as: :paymentable, dependent: :destroy
    accepts_nested_attributes_for :order_items, reject_if: :check_rejectable?, allow_destroy: true
    accepts_nested_attributes_for :property_plans, allow_destroy: true
    enum with_gst: %i[false true]
    after_create :modify_account_balance
    after_update :update_account_balance
    has_many :remarks, as: :remarkable
    has_many :plot_divisions, as: :plot_division_able
    accepts_nested_attributes_for :remarks, allow_destroy: true
    before_create :generate_guid
    has_many :follow_ups, as: :followable, dependent: :destroy
    accepts_nested_attributes_for :follow_ups, allow_destroy: true

    has_paper_trail ignore: [:updated_at]

    # Anything not fully settled, in either direction — Jama (still owed to the
    # shop) or Benam (overpaid). This is what the Outstanding tile counts.
    #
    # Ransack hands a scope the param's value, so each of these takes it and
    # ignores it: q[outstanding]=1 and q[outstanding]=true both mean the same
    # thing here. Ransack already skips the scope entirely for "" / "false" / "0",
    # so an absent tile filter never applies one.
    scope :outstanding, lambda { |_ = true|
      where("ABS(#{remaining_sql}) >= ?", SETTLEMENT_EPSILON)
    }

    scope :settled, lambda { |_ = true|
      where("ABS(#{remaining_sql}) < ?", SETTLEMENT_EPSILON)
    }

    # Orders money has actually come in against, counting delivery payments — the
    # Received tile. amount alone would miss orders paid entirely via deliveries.
    scope :received, lambda { |_ = true|
      where("COALESCE(#{quoted_table_name}.amount, 0) + #{delivered_sum_sql(:amount)} > 0")
    }
  end

  # The order an order_id names when it arrives without its side (a form field,
  # an old link): the side `type` names when it is one, else whichever side has
  # the id — an id from before the split is on exactly one of them.
  def self.find_order(id, type = nil)
    return type.constantize.find(id) if %w[SaleOrder PurchaseOrder].include?(type.to_s)

    SaleOrder.find_by(id: id) || PurchaseOrder.find(id)
  end

  class_methods do
    # The delivery tables this tenant has, with their order_id: tenant schemas
    # differ, and some were restored without the split tables.
    def present_delivery_models(models)
      cache = connection.schema_cache
      models.select do |model|
        cache.data_source_exists?(model.table_name) && cache.columns_hash(model.table_name).key?('order_id')
      end
    end

    # SUM of one column over an order's delivery rows, as SQL correlated to the
    # outer order row. One subquery per delivery table rather than JOINs:
    # joining two has-many tables onto orders multiplies each one's rows by the
    # other's and inflates both sums. Built from each model's own relation so the
    # split tables' soft-delete scope applies. COALESCE because an order with no
    # deliveries has a NULL sum, and it still has to count as unsettled.
    def delivered_sum_sql(column)
      sums = delivery_models.map do |model|
        table = model.table_name
        "(#{model.where("#{table}.order_id = #{quoted_table_name}.id").select("COALESCE(SUM(#{table}.#{column}), 0)").to_sql})"
      end
      sums.empty? ? '0' : sums.join(' + ')
    end

    # Settlement state of an order, in SQL: the same arithmetic as #remaining,
    # pushed down to the database so the summary tiles on the order list have
    # something to filter on. Keep the two in step.
    def remaining_sql
      t = quoted_table_name
      "COALESCE(#{t}.total_bill, 0) - COALESCE(#{t}.discount_price, 0) - COALESCE(#{t}.amount, 0)" \
        " - (#{delivered_sum_sql(:discount_price)}) - (#{delivered_sum_sql(:amount)})"
    end

    # Sum of one column over the delivery rows of every order in `orders`, for
    # the summary figures on the order list.
    def delivered_total(orders, column)
      delivery_models.sum { |model| model.where(order_id: orders.select(:id)).sum(column).to_f }
    end

    # Ransack will not call a scope unless it is named here.
    def ransackable_scopes(_auth_object = nil)
      %i[outstanding settled received]
    end

    # Daily voucher number, counted separately for sale and purchase orders.
    # MAX + 1 rather than COUNT + 1: once one of today's orders is deleted, the
    # count drops below the highest number already issued and COUNT + 1 hands
    # that number out a second time. Archived orders count too, or restoring
    # one would bring back a number issued again meanwhile.
    def next_voucher_id(transaction_type)
      scope = respond_to?(:with_deleted) ? with_deleted : all
      scope.where(transaction_type: transaction_type, created_at: Time.zone.now.all_day).maximum(:voucher_id).to_i + 1
    end
  end

  # How far apart archiving stamped the order and what went with it; restore
  # brings back only those (as VoucherPersistence::RESTORE_WINDOW).
  RESTORE_WINDOW = 1.minute

  # The list's Delete, on the paranoid sides (SaleOrder, PurchaseOrder): the
  # order moves to Archived and its advance comes off the party's ledger and
  # the account -- the ledger row, the payment and the follow-ups are
  # soft-deleted with it, at one moment, which is what #restore_archived!
  # brings back. Its lines, payment plans and images stay as they are: none of
  # them can be soft-deleted, and destroy's callbacks would delete them for
  # good. Refusing an order that has deliveries is the caller's.
  def archive!
    transaction do
      ledger_book&.destroy!
      payment.each(&:destroy!)
      follow_ups.each(&:destroy!)
      # #delete skips destroy's callbacks, the paper trail's among them; the
      # order's Logs still show the archive.
      paper_trail.record_destroy('before')
      delete
    end
  end

  def restore_archived!
    restore!(recursive: true, recovery_window: RESTORE_WINDOW)
  end

  # Delete permanently, on Archived: the order and everything archived with it,
  # for good, its lines, payment plans and images too. An invoice that still
  # names it is kept and only loses the link.
  def purge!
    transaction do
      self.class.delivery_models.each { |model| model.with_deleted.where(order_id: id).update_all(order_id: nil) }
      # really_destroy! reaches a has_one only while it is live, and this one
      # was archived with the order.
      key = self.class.reflect_on_association(:ledger_book).foreign_key
      LedgerBook.with_deleted.where(key => id).find_each(&:really_destroy!)
      really_destroy!
    end
  end

  def check_rejectable?(attributes)
    attributes['product_id'].blank? && attributes['item_id'].blank?
  end

  # The sale side of the order screens (customers, sale prices, ?sale=true on the
  # legacy list).
  def sale_side?
    %w[Sale Outward].include?(transaction_type)
  end

  # This order's delivery rows (see .delivery_models), each table in the order
  # its rows were made.
  def deliveries
    @deliveries ||= self.class.delivery_models.flat_map { |model| model.where(order_id: id).order(:id).to_a }
  end

  def reload(*)
    @deliveries = nil
    super
  end

  def delivered?
    deliveries.any?
  end

  def delivered_bill
    deliveries.sum { |delivery| delivery.total_bill.to_f }
  end

  def delivered_discount
    deliveries.sum { |delivery| delivery.discount_price.to_f }
  end

  def delivered_amount
    deliveries.sum { |delivery| delivery.amount.to_f }
  end

  # The lines' GST. A GST order's total_bill includes it, as a GST invoice's
  # does (orders:include_gst fixes the orders saved before it did); other
  # orders' lines carry none, so 0. Reads the lines already loaded when they are.
  def gst_total
    order_items.sum { |line| line.gst_amount.to_f }
  end

  # The bill without its GST: the Total Bill a GST order's invoice prints above
  # Total Bill GST (which is total_bill).
  def bill_before_gst
    total_bill.to_f - gst_total
  end

  # What is left after the order's own discount and advance and every
  # delivery's: positive is Jama, negative is Benam. .remaining_sql is the same
  # sum in SQL.
  def remaining
    total_bill.to_f - discount_price.to_f - amount.to_f - delivered_discount - delivered_amount
  end

  # Which side of the party's ledger the advance (amount) lands on. The legacy
  # invoice's rule for its paid amount (Pos::PurchaseSaleDetailsController#create):
  # what a customer pays on a sale is a credit; what we pay out — on a purchase,
  # or to a party in the Supplier group — is a debit.
  def advance_ledger_entry
    paid = amount.to_f
    if transaction_type == 'Sale' && sys_user&.user_group != 'Supplier'
      { debit: 0, credit: paid }
    else
      { debit: paid, credit: 0 }
    end
  end

  # The party's ledger row for the advance, written once when the order is
  # booked; #update_account_balance keeps it in step after that. Its running
  # balance carries on from the party's balance: the opening balance and every
  # entry so far, as LedgerBook.refresh_party_balances sums them. It used to
  # carry on from the last entry's stored balance, and from the opening balance
  # whenever that was 0 -- so a party who had settled up got their opening
  # balance back, and a stale stored balance was copied forward.
  def book_advance_in_ledger!
    previous = sys_user&.opening_balance.to_f +
               LedgerBook.where(sys_user_id: sys_user_id).sum(Arel.sql('COALESCE(credit,0) - COALESCE(debit,0)')).to_f
    entry = advance_ledger_entry
    create_ledger_book!(
      sys_user_id: sys_user_id, account_id: account_id, **entry,
      balance: previous + entry[:credit] - entry[:debit],
      comment: "Booking ##{id}  ||  #{created_at.strftime('%-d/%-m/%Y')} #{Time.zone.now.strftime('at %I:%M%p')}"
    )
  end

  # A file transfer's fee: a paid sale of the "File Transfer fee" product to the
  # booking's new holder, delivered against the order, with its own ledger row
  # (debit and credit both the fee, so the holder's balance does not move).
  # Was SysUsersController#create_transfer_fee, on the legacy voucher.
  def book_transfer_fee!(fee:, account_id:, sys_user:, user_name:)
    fee = fee.to_i
    sale = Sale.new(sys_user_id: sys_user.id, kind: 'Sale', total_bill: fee, amount: fee, status: 'Clear',
                    comment: 'Transfer fees', account_id: account_id.to_i, order_id: (sale_side? ? id : nil),
                    user_name: user_name)
    sale.sale_items.build(quantity: 1, sale_price: fee, total_sale_price: fee, kind: 'Sale', purchase_sale_type: 'Sale_type',
                          product_id: Product.find_by(title: 'File Transfer fee')&.id)
    sale.save!
    sale.create_ledger_book!(sys_user_id: sys_user.id, debit: fee, credit: fee, balance: sys_user.balance.to_f,
                             comment: "Voucher #{sale.code_or_number}  ||  #{Time.zone.now.strftime('at %I:%M%p')}")
    sale.sync_bill_payment!
    sale
  end

  # The public link printed as the order's QR code. /orders/<guid> is the
  # address older prints carry, so it stays the address; it finds the order on
  # either side.
  def qr_link
    "#{PosSetting.first.website}/orders/#{guid}?receivable=#{PosSetting.first.company_mask}"
  end

  def update_account_balance
    links.first&.update(qrcode: qr_link) || links.create(qrcode: qr_link)
    sync_advance_payment

    return unless ledger_book

    ledger_book.update(sys_user_id: sys_user_id, account_id: account_id, **advance_ledger_entry)
    sys_user.update(balance: sys_user.opening_balance.to_f + (sys_user.ledger_books.sum(:credit) - sys_user.ledger_books.sum(:debit)))
  end

  def modify_account_balance
    links.first&.update(qrcode: qr_link) || links.create(qrcode: qr_link)
    return unless books_advance_payment?

    comment = if advance_cash_side == :debit
                'Purchase Order'
              else
                "Booking ##{id}  ||  #{created_at.strftime('%d/%b/%y at %I:%M%p')}"
              end
    payment.create(account_id: account_id, advance_cash_side => amount.to_f, comment: comment)
  end

  # The advance goes to the order's account only when there is one and
  # something was paid, as a voucher's paid amount does
  # (VoucherHeader#books_cash_payment?). A booking with no advance used to get
  # a payment of 0 there, listed among the account's payments with both sides
  # empty -- and an order saved with no payment at all failed its next edit,
  # which read the account off that payment.
  def books_advance_payment?
    account_id? && amount.to_f.nonzero?
  end

  # Out of the account (debit) on a purchase or inward order, into it (credit)
  # otherwise. An inward order used to take credit when booked and debit from
  # its first edit; it takes debit from the start now.
  def advance_cash_side
    %w[Purchase Inward].include?(transaction_type) ? :debit : :credit
  end

  # After an edit the advance's payment follows the order: written when an
  # advance is entered on an order that had none, rewritten in place, or
  # taken away for good when it goes back to 0 or the account is cleared
  # (really_destroy!, as VoucherHeader#sync_cash_payment). The accounts it
  # leaves and lands on are brought up to date; the running balances on their
  # payments follow in AccountPaymentJob.
  def sync_advance_payment
    rows = payment.to_a
    unless books_advance_payment?
      return if rows.empty?

      rows.each(&:really_destroy!)
      payment.reset
      Account.where(id: rows.map(&:account_id).uniq).find_each(&:refresh_amount!)
      return
    end

    comment = advance_cash_side == :debit ? 'Edit Purchase Order' : 'Edit Sale Order'
    attributes = { account_id: account_id, advance_cash_side => amount.to_f, comment: comment }
    return payment.create(attributes) if rows.empty?

    payment.update_all(attributes)
    Account.where(id: (rows.map(&:account_id) << account_id).uniq).find_each(&:refresh_amount!)
  end

  def order_item_per_cost
    return [0, 0] unless order_items.present?

    first_line = order_items.first
    quantity   = first_line.quantity.to_f
    cost_price = first_line.cost_price.to_f
    avg_carriage_loading = carriage.to_f.positive? || loading.to_f.positive? ? (carriage.to_f + loading.to_f) / first_line.quantity : 0
    [(cost_price + avg_carriage_loading).round(2), quantity]
  end

  def order_item_quantity
    order_items.present? ? order_items.first.quantity.to_f : 0
  end

  def order_item_measurement_quantity
    return 1 unless order_items.present?

    order_items.first.item.present? ? order_items.first.item.measurement_quantity.to_f : 0.1
  end

  def order_items_names_and_quantity
    return 0 unless order_items.present?

    order_items.map do |item|
      # A purchase line's rate and total are its cost_price / total_cost_price;
      # its sale_price is the product's, and total_sale_price is never written.
      price, total = sale_side? ? [item.sale_price, item.total_sale_price] : [item.cost_price, item.total_cost_price]
      if item.product_id.present?
        product = Product.find_by_id(item.product_id)
        [product&.title, item.quantity, price, total, item.expiry_date, item.product&.category_title,
         product&.item_type&.title, product&.code, product&.marla, product&.square_feet]
      else
        custom_item = Item.find(item.item_id)
        [custom_item.title, item.quantity, price, total, item.expiry_date, custom_item.item_type.title]
      end
    end
  end

  def order_plot_dealer
    return 0 unless order_items.present?

    order_items.select { |item| item.product_id.present? }.map { |item| Product.find_by_id(item.product_id)&.staff_deal }
  end

  # Unique across both sides and the legacy table, archived orders included:
  # the public /orders/<guid> link has to find exactly one order.
  def generate_guid
    self.guid = SecureRandom.hex(6)
    taken = [SaleOrder, PurchaseOrder, Order].any? do |model|
      (model.respond_to?(:with_deleted) ? model.with_deleted : model).exists?(guid: guid)
    end
    generate_guid if taken
  end
end
