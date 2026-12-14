# frozen_string_literal: true

# A Product's or Item's stock held per branch (BranchStock): every change of
# its stock is the branch's that BranchStock.within names at the time -- the
# main branch's when none is named. A model callback, like StockLoggable, so
# every writer that saves the record is followed; writers that skip
# callbacks (update_all, increment!) land in the main branch.
module BranchStocked
  extend ActiveSupport::Concern

  included do
    has_many :branch_stocks, as: :stockable

    after_create :follow_branch_opening_stock
    after_update :follow_branch_stock, if: :saved_change_to_stock?
  end

  class_methods do
    # Adds branch_stock: the stock in +branch_ids+ (public ids; nil = all).
    def with_branch_stock(branch_ids)
      select("#{table_name}.*", "#{BranchStock.stock_sql(self, branch_ids)} AS branch_stock")
    end
  end

  # The stock in the branches a list was read for (.with_branch_stock), else
  # the total.
  def scoped_stock
    has_attribute?(:branch_stock) ? self[:branch_stock].to_f : stock.to_f
  end

  private

  def follow_branch_opening_stock
    BranchStock.shift!(self, stock.to_f) if Branch.available?
  end

  def follow_branch_stock
    return unless Branch.available?

    before, after = saved_change_to_stock
    BranchStock.shift!(self, after.to_f - before.to_f)
  end
end
