# Shared behaviour for the four cold-storage documents that used to be rows in
# `orders` / `purchase_sale_details` distinguished by a transaction_type.
#
# Each including model owns its own table, so the type is implicit and the
# posting rules -- which used to be copy-pasted into the controllers and
# re-derived on every edit -- live here instead. A document posts exactly one
# account Payment and one LedgerBook entry when it is created, and keeps both in
# step when it is edited.
#
# Naming is derived from the model name, so a model only has to declare its
# direction:
#
#   ColdStorageInward -> reference_key       :cold_storage_inward_id
#                        items_association   :cold_storage_inward_items
#                        item_class_name     "ColdStorageInwardItem"
module InwardOutwardDocument
  extend ActiveSupport::Concern

  module ClassMethods
    # Foreign key every dependent (items, ledger_book) uses to point back here.
    def reference_key
      "#{name.underscore}_id"
    end

    def document_association
      name.underscore.to_sym
    end

    def items_association
      :"#{name.underscore}_items"
    end

    def item_class_name
      "#{name}Item"
    end

    # Human label used in ledger/payment comments ("Cold Storage Inward").
    def document_label
      name.underscore.humanize.titleize
    end
  end

  included do
    acts_as_paranoid

    belongs_to :sys_user
    belongs_to :account, optional: true

    has_many items_association,
             class_name: item_class_name,
             foreign_key: reference_key,
             inverse_of: document_association,
             dependent: :destroy
    accepts_nested_attributes_for items_association,
                                  reject_if: :item_rejectable?,
                                  allow_destroy: true

    has_one :ledger_book, foreign_key: reference_key, inverse_of: false, dependent: :destroy
    has_many :payments, as: :paymentable, dependent: :destroy

    has_many_attached :document_images
    has_many :links, as: :linkable
    has_many :follow_ups, as: :followable, dependent: :destroy
    has_many :remarks, as: :remarkable
    accepts_nested_attributes_for :links, reject_if: :all_blank, allow_destroy: true
    accepts_nested_attributes_for :follow_ups, allow_destroy: true
    accepts_nested_attributes_for :remarks, allow_destroy: true

    has_paper_trail ignore: [:updated_at]

    before_create :assign_guid
    before_create :assign_voucher_id
    after_create :post_account_payment
    after_create :post_ledger_book
    after_update :sync_account_payment
    after_update :sync_ledger_book

    # Generic alias so v2 views and reports can talk about line items without
    # knowing which of the four documents they are rendering.
    alias_method :line_items, items_association
    alias_method :line_items=, :"#{items_association}="
  end

  # --- overridable posting rules -------------------------------------------

  # :debit or :credit -- which side of the cash/bank account this document hits.
  def account_direction
    raise NotImplementedError, "#{self.class} must define #account_direction"
  end

  # Amount owed on this document, after discount.
  def bill_amount
    total_bill.to_f - discount_price.to_f
  end

  # Customer ledger entry as { debit:, credit: }.
  def ledger_entry_sides
    raise NotImplementedError, "#{self.class} must define #ledger_entry_sides"
  end

  def ledger_comment_prefix
    'Voucher'
  end

  # --- posting -------------------------------------------------------------

  def post_account_payment
    return unless account_id?

    payments.create(account_id: account_id, account_direction => amount.to_f,
                    comment: posting_comment)
  end

  def sync_account_payment
    return unless account_id?

    payments.update_all(
      account_id: account_id, account_direction => amount.to_f,
      comment: "Edit #{posting_comment}"
    )
    recalculate_account_balance
  end

  def post_ledger_book
    return if sys_user_id.blank?

    sides = ledger_entry_sides
    LedgerBook.create!(
      { sys_user_id: sys_user_id, account_id: account_id,
        balance: sys_user.balance.to_f + sides[:credit].to_f - sides[:debit].to_f,
        comment: posting_comment, reference_key => id }.merge(sides)
    )
  end

  def sync_ledger_book
    return if ledger_book.blank?

    ledger_book.update(ledger_entry_sides.merge(sys_user_id: sys_user_id, account_id: account_id))
  end

  def posting_comment
    "#{ledger_comment_prefix} ##{id}  ||  " \
      "#{created_at.strftime('%-d/%-m/%Y')} #{created_at.strftime('at %I:%M%p')}"
  end

  def reference_key
    self.class.reference_key
  end

  private

  def recalculate_account_balance
    return if account.blank?

    account.update(amount: account.payments.sum(:credit) - account.payments.sum(:debit))
  end

  def assign_guid
    self.guid = SecureRandom.hex(6)
    assign_guid if self.class.unscoped.exists?(guid: guid)
  end

  # Per-day sequence number shown on the printed voucher.
  def assign_voucher_id
    return if voucher_id.present?

    day = (created_at || Time.zone.now)
    self.voucher_id = self.class.unscoped.where(created_at: day.beginning_of_day..day.end_of_day).count + 1
  end

  # A line item with neither a product nor an item is an empty form row.
  def item_rejectable?(attributes)
    attributes['product_id'].blank? && attributes['item_id'].blank?
  end
end
