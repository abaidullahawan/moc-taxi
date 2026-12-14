# frozen_string_literal: true

# Shared behaviour for the split voucher line items (SaleItem, PurchaseItem,
# SaleReturnItem, PurchaseReturnItem).
#
# Each of those models moves stock in its own direction through its
# create_item_stock / destroy_item_stock callbacks. This concern covers what
# the callbacks cannot do on their own:
#
#   * Soft delete. Archiving a voucher soft-deletes its lines (their
#     destroy_item_stock releases the stock), and Restore brings them back:
#     the voucher restores them recursively and #create_item_stock takes the
#     stock again. They used to be hard-deleted, so a restored voucher had no
#     lines at all.
#   * #restock_for_edit. A voucher edit saves changed lines through nested
#     attributes, which runs neither create nor destroy callbacks, so stock
#     stayed where the original quantity had put it.
module VoucherLineItem
  extend ActiveSupport::Concern
  # Amounts and quantities are DECIMAL in MySQL, Float in Ruby.
  include FloatAmounts

  # Attributes that decide how a line moves stock. Models add to this where
  # more of the line feeds stock (PurchaseItem: cost and sale price).
  STOCK_ATTRIBUTES = %w[product_id item_id quantity purchase_sale_type kind].freeze

  # The stock log (ProductStockLog) names the voucher behind every movement a
  # line makes, and the stock moves in the line's branch (BranchStock).
  # Prepended, so it wraps each model's own stock methods however they are
  # reached: create/destroy/restore callbacks or #restock_for_edit.
  module StockAttribution
    def create_item_stock
      BranchStock.within(stock_branch_id) { ProductStockLog.attributing(voucher) { super } }
    end

    def destroy_item_stock
      BranchStock.within(stock_branch_id) { ProductStockLog.attributing(voucher) { super } }
    end
  end

  included do
    prepend StockAttribution
    acts_as_paranoid
    # Reports and dashboards read only the user's branches (BranchReadScope)
    # and history (HistoryReadScope, by the line's voucher date).
    include BranchReadScope
    include HistoryReadScope

    before_create :inherit_voucher_kind
    # The branch the line's stock goes to and comes back from: the voucher's
    # when the line was made, so archiving or restoring it later moves the
    # same branch's stock.
    before_create :inherit_voucher_branch
    before_real_destroy :remember_state_for_real_destroy
    before_destroy :remember_state_for_destroy
    # paranoia runs the restore callbacks even for a line it left deleted
    # (outside the recovery window), so only a line that came back takes stock.
    after_restore :create_item_stock, unless: :paranoia_destroyed?
  end

  # The line as it stands, for #restock_for_edit to compare against once the
  # voucher's edit has been saved.
  def stock_snapshot
    attributes.slice(*stock_attributes, 'cost_price', 'sale_price', 'branch_id')
  end

  # Corrects stock for an edited line, as if the line had been removed as it
  # was (+before+, a #stock_snapshot) and added back as it is now. Lines added
  # or removed by the edit went through their own create/destroy callbacks and
  # must not come through here.
  def restock_for_edit(before)
    return unless restock_needed?(before)

    # One block around both halves, so the stock log records the edit's net
    # change (5 -> 3 is one +2) rather than the reversal and the re-apply.
    # The reversal is made in the branch the line was in (the snapshot's), the
    # re-apply in the voucher's, which the edit may have changed.
    ProductStockLog.attributing(voucher) do
      self.class.new(before).destroy_item_stock
      update_column(:branch_id, voucher.branch_id) if branch_moved?
      create_item_stock
    end
  end

  # The voucher this line is on, under the legacy line's association name, for
  # the templates and reports shared with legacy lines.
  def purchase_sale_detail
    voucher
  end

  private

  def stock_attributes
    STOCK_ATTRIBUTES
  end

  # Whether the edit changed anything this line's stock depends on.
  def restock_needed?(before)
    stock_attributes.any? { |attr| before[attr] != self[attr] } || branch_moved?
  end

  # The voucher has been moved to another branch than this line's stock is in.
  def branch_moved?
    has_attribute?(:branch_id) && voucher.respond_to?(:branch_id) && !Branch.same?(branch_id, voucher.branch_id)
  end

  # The branch this line's stock is in: its own, or the voucher's on a tenant
  # whose line table has no branch_id.
  def stock_branch_id
    return branch_id if has_attribute?(:branch_id)

    voucher.branch_id if voucher.respond_to?(:branch_id)
  end

  def inherit_voucher_branch
    return unless has_attribute?(:branch_id) && voucher.respond_to?(:branch_id)

    self.branch_id = voucher.branch_id
  end

  # SaleItem -> sale, SaleReturnItem -> sale_return, and so on.
  def voucher
    public_send(self.class.name.delete_suffix('Item').underscore)
  end

  # Lines were saved without a kind, so PaymentBalanceJob, which totals them
  # by kind, never counted a split voucher.
  def inherit_voucher_kind
    self.kind ||= voucher&.kind
  end

  # really_destroy! stamps deleted_at before it runs the destroy callbacks, so
  # whether this line still held stock is decided here, ahead of that.
  def remember_state_for_real_destroy
    @real_destroy = true
    @stock_already_released = paranoia_destroyed?
  end

  def remember_state_for_destroy
    @stock_already_released = paranoia_destroyed? unless @real_destroy
  end

  # A line soft-deleted with its voucher released its stock then; permanently
  # deleting it later must not release it a second time.
  def stock_already_released?
    @stock_already_released
  end
end
