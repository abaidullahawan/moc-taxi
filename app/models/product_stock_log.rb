# frozen_string_literal: true

# One change to a product's or raw item's stock: by how much (+ in, - out),
# from what to what, who made it and what caused it.
#
# Rows come from StockLoggable, which calls .capture whenever a Product or Item
# is saved with a new stock, and from ProductStock (a Stock Detail row), which
# logs its own changes against its product with itself as the source; there
# stock_before/stock_after are the row's figures, not the product's total.
# The cause is, in order of precision:
#   source           the document that moved the stock — set by .attributing,
#                    which the voucher line classes wrap their stock code in
#   origin/origin_id the screen ("controller_path#action") and the record id
#                    the request was acting on (ApplicationController)
# The few writers that skip model callbacks call .record! themselves.
# branch_id is the branch the change was made in (BranchStock.within; NULL =
# the main branch): one edit that moves a line between branches logs a row in
# each.
class ProductStockLog < ApplicationRecord
  # Products and items are soft-deleted; their history still names them.
  belongs_to :stockable, -> { with_deleted }, polymorphic: true
  belongs_to :source, polymorphic: true, optional: true

  scope :stock_in,  -> { where('quantity > 0') }
  scope :stock_out, -> { where('quantity < 0') }

  # A stock written back as the same figure (12.0 over 12) is not a movement.
  EPSILON = 1e-9

  class << self
    # A product's or item's stock was saved as +after+ over +before+. Inside an
    # .attributing block the change is held and netted; otherwise written now.
    def capture(stockable, before, after, note: nil)
      note ||= Current.stock_note
      before = before.to_f
      after  = after.to_f
      return if (after - before).abs < EPSILON

      branch_id = Current.stock_branch_id
      if (batch = Current.stock_batch)
        entry = (batch[[stockable.class.base_class.name, stockable.id, branch_id]] ||=
                   { stockable: stockable, before: before, note: note, branch_id: branch_id })
        entry[:after] = after
      else
        write(stockable, before, after, note, branch_id)
      end
    end

    # Attributes every stock change made inside the block to +source+ (the
    # document a line belongs to), and writes one row per product/item with its
    # NET change when the outermost block ends: editing a line from 5 to 3 logs
    # one +2, not the +5 / -3 the stock code makes on the way. Nested blocks
    # join the outer one. Rows are written inside whatever transaction is open,
    # so a save that fails leaves no log behind.
    def attributing(source)
      return yield if Current.stock_batch

      Current.stock_source = source
      Current.stock_batch  = {}
      begin
        result  = yield
        pending = Current.stock_batch
        Current.stock_batch = nil
        pending.each_value do |entry|
          next if (entry[:after] - entry[:before]).abs < EPSILON

          write(entry[:stockable], entry[:before], entry[:after], entry[:note], entry[:branch_id])
        end
        result
      ensure
        Current.stock_batch  = nil
        Current.stock_source = nil
      end
    end

    # For writers that change stock without model callbacks (update_all,
    # increment!): the caller supplies the before/after figures.
    def record!(stockable, before:, after:, note: nil, source: nil)
      return capture(stockable, before, after, note: note) unless source

      attributing(source) { capture(stockable, before, after, note: note) }
    end

    # Stock moved between branches (BranchStock.move!): +quantity+ out of
    # (-) or into (+) one branch, the total the same before and after.
    def record_move!(stockable, quantity, branch_id, source: nil, note: nil)
      user = Current.user
      total = stockable.stock.to_f
      create!(
        **(branch_column? ? { branch_id: Branch.stored_id(branch_id) } : {}),
        stockable: stockable,
        quantity: quantity.to_f.round(6),
        stock_before: total,
        stock_after: total,
        user_id: user&.id,
        user_name: user ? (user.name.presence || user.email) : 'System',
        source: source,
        origin: Current.request_origin,
        origin_id: Current.request_origin_id,
        note: note
      )
    end

    private

    def write(stockable, before, after, note, branch_id = nil)
      user = Current.user
      create!(
        **(branch_column? ? { branch_id: branch_id } : {}),
        stockable: stockable,
        quantity: (after - before).round(6),
        stock_before: before,
        stock_after: after,
        user_id: user&.id,
        user_name: user ? (user.name.presence || user.email) : 'System',
        source: Current.stock_source,
        origin: Current.request_origin,
        origin_id: Current.request_origin_id,
        note: note
      )
    end

    # Tenant schemas differ; one whose branches migration has not run has no
    # branch_id here.
    def branch_column?
      column_names.include?('branch_id')
    end
  end
end
