# frozen_string_literal: true

# A product's or raw item's stock in a branch other than the main one. The
# main branch's is what the total (products.stock / items.stock) leaves over,
# so it has no row (see Branch).
#
# Rows move with the total: BranchStocked (on Product and Item) hands every
# change of a stockable's stock to .shift!, under the branch .within names --
# the voucher lines wrap their stock code in it (VoucherLineItem). A change
# made outside any .within block is the main branch's, and needs no row.
class BranchStock < ApplicationRecord
  belongs_to :branch
  belongs_to :stockable, -> { with_deleted }, polymorphic: true

  EPSILON = 1e-9

  class << self
    # Every stock change made inside the block is +branch_id+'s. Nested blocks
    # name their own branch and give the outer one back when they end.
    def within(branch_id)
      previous = Current.stock_branch_id
      Current.stock_branch_id = Branch.stored_id(branch_id)
      yield
    ensure
      Current.stock_branch_id = previous
    end

    # +stockable+'s stock moved by +change+: the branch's row moves with it.
    # One statement, so two requests moving one product never lose a change.
    def shift!(stockable, change, branch_id = Current.stock_branch_id)
      id = Branch.stored_id(branch_id)
      change = change.to_f.round(6)
      return if id.nil? || change.abs < EPSILON

      now = Time.current
      connection.execute(sanitize_sql_array([<<~SQL.squish, id, stockable.class.base_class.name, stockable.id, change, now, now, change, now]))
        INSERT INTO branch_stocks (branch_id, stockable_type, stockable_id, quantity, created_at, updated_at)
        VALUES (?, ?, ?, ?, ?, ?)
        ON DUPLICATE KEY UPDATE quantity = quantity + ?, updated_at = ?
      SQL
    end

    # { stockable id => stock } of +klass+ records +ids+ in +branch_ids+
    # (public ids; nil = every branch, the total).
    def quantities(klass, ids, branch_ids = nil)
      ids = Array(ids).compact.map(&:to_i).uniq
      totals = klass.unscoped.where(id: ids).pluck(:id, :stock).to_h { |id, stock| [id, stock.to_f] }
      return totals if ids.empty? || all_branches?(branch_ids)

      wanted = Branch.stored_ids(branch_ids)
      rows = where(stockable_type: klass.base_class.name, stockable_id: ids).group(:stockable_id, :branch_id).sum(:quantity)
      totals.to_h do |id, total|
        held = rows.select { |(stockable_id, _), _| stockable_id == id }
        mine = held.sum { |(_, branch_id), qty| wanted.include?(branch_id) ? qty.to_f : 0.0 }
        mine += total - held.values.sum(&:to_f) if wanted.include?(nil)
        [id, mine.round(6)]
      end
    end

    # One record's stock in one branch (public id; nil = the main branch).
    def quantity(stockable, branch_id)
      quantities(stockable.class, [stockable.id], [Branch.public_id(branch_id)])[stockable.id].to_f
    end

    # [[branch, stock]] for every active branch, plus any other holding stock.
    def breakdown(stockable)
      breakdowns(stockable.class, [stockable.id])[stockable.id] || []
    end

    # { stockable id => [[branch, stock]] } of +klass+ records +ids+, as
    # .breakdown, in one go for a list.
    def breakdowns(klass, ids)
      ids = Array(ids).compact.map(&:to_i).uniq
      return {} if ids.empty? || !Branch.available?

      totals = klass.unscoped.where(id: ids).pluck(:id, :stock).to_h { |id, stock| [id, stock.to_f] }
      rows = Hash.new { |h, k| h[k] = {} }
      where(stockable_type: klass.base_class.name, stockable_id: ids)
        .pluck(:stockable_id, :branch_id, :quantity).each { |id, branch_id, qty| rows[id][branch_id] = qty.to_f }
      holding = rows.values.flat_map { |held| held.reject { |_, qty| qty.abs < EPSILON }.keys }.uniq
      branches = (Branch.choices + Branch.with_deleted.where(id: holding).to_a).uniq(&:id)
      totals.to_h do |id, total|
        held = rows.fetch(id, {})
        main = (total - held.values.sum).round(6)
        [id, branches.map { |branch| [branch, branch.main? ? main : held.fetch(branch.id, 0.0)] }]
      end
    end

    # Hand edit (the product form): +stockable+'s stock in a branch made
    # +qty+, the total moving by the difference. Saved through the model, so
    # the change is logged and the branch row follows (BranchStocked).
    # note: the log row's (a new product's other branches: its opening stock).
    def set!(stockable, branch_id, qty, note: nil)
      change = qty.to_f - quantity(stockable, branch_id)
      return true if change.abs < EPSILON

      within(branch_id) do
        Current.set(stock_note: note) { stockable.update!(stock: stockable.stock.to_f + change) }
      end
    end

    # +qty+ of +stockable+ moved from one branch to another (a stock
    # transfer): out of one, into the other, the total unchanged, with a log
    # row in each.
    def move!(stockable, from, to, qty, source: nil)
      qty = qty.to_f
      return if qty.abs < EPSILON || Branch.same?(from, to)

      shift!(stockable, -qty, from)
      shift!(stockable, qty, to)
      ProductStockLog.record_move!(stockable, -qty, from, source: source, note: "Transfer to #{Branch.title_for(to)}")
      ProductStockLog.record_move!(stockable, qty, to, source: source, note: "Transfer from #{Branch.title_for(from)}")
    end

    # SQL for a stockable table's stock in +branch_ids+ (public ids), for a
    # select or an order: the total, less the rows of the other branches when
    # the main branch is one of them, or else the rows of these.
    def stock_sql(klass, branch_ids)
      table = klass.table_name
      return "COALESCE(#{table}.stock, 0)" if all_branches?(branch_ids)

      wanted = Branch.stored_ids(branch_ids)
      others = wanted.compact
      rows = "SELECT COALESCE(SUM(bs.quantity), 0) FROM branch_stocks bs " \
             "WHERE bs.stockable_type = #{connection.quote(klass.base_class.name)} AND bs.stockable_id = #{table}.id"
      if wanted.include?(nil)
        excluded = others.any? ? " AND bs.branch_id NOT IN (#{others.join(',')})" : ''
        "(COALESCE(#{table}.stock, 0) - (#{rows}#{excluded}))"
      else
        "(#{rows} AND bs.branch_id IN (#{others.presence&.join(',') || 'NULL'}))"
      end
    end

    # Whether +branch_ids+ (public ids; nil = all) take in every branch, so
    # the total stands for them.
    def all_branches?(branch_ids)
      return true if branch_ids.nil? || !Branch.available?

      wanted = Branch.stored_ids(branch_ids)
      held = Branch.with_deleted.where.not(id: Branch.main_id).pluck(:id)
      wanted.include?(nil) && (held - wanted).empty?
    end
  end
end
