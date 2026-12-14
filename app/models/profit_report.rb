# frozen_string_literal: true

# Daily ProfitReport Model
#
# A ProfitReport stores user-selected date ranges (sale, purchase, expense,
# salary) and the totals fetched for those ranges. Totals are snapshotted on
# create/update via #calculate_totals! and can be refreshed at any time.
#
# Profit is computed by stock movement (trading account form):
#
#   stock change  = (purchased qty − sold qty) × last cost price   [per item]
#   gross profit  = total sale + stock change − purchases
#   net profit    = gross profit − expenses − salaries − miscellaneous
#
# Opening (previous) stock needs no separate figure: valued at the same last
# cost price it appears in both opening and closing stock and cancels out —
# only the change matters. Units sold from old stock therefore get charged
# through the negative stock change, and goods purchased but not yet sold are
# neutral (their cost is offset by the stock they add). This works even when
# sale lines carry no recorded cost price.
#
# Manufacturing mode (materials_consumed): for businesses that buy raw
# materials and sell manufactured products, consumption is never recorded so
# the computed stock change is fictitious — the flag charges purchases in
# full instead (gross profit = sale − purchases).
class ProfitReport < ApplicationRecord
  acts_as_paranoid
  has_paper_trail ignore: [:updated_at]

  validate :ranges_must_have_a_date
  validate :ranges_must_be_ordered

  # Fetch the totals for each selected range and store them on the record.
  # Sale and purchase money totals are bill-level (the invoice's
  # total_bill, filtered by the bill's date) so they reconcile exactly with
  # the sales/purchases listing pages the Verify links open; quantities and
  # the stock change come from the bills' item lines. Both are net of
  # returns. The stock change is computed per item key — purchases may
  # reference items while sales reference products, so both ids form the
  # key — and valued at the item's last known cost price (latest purchase
  # line, falling back to the item/product master cost; unknown costs count
  # 0). Expenses come from ExpenseEntry (paid amount + unpaid credit),
  # salaries from Salary (Salary#booked_amount — the same figure the staff
  # ledger debits).
  def calculate_totals!
    sale_range     = range(sale_from, sale_to)
    purchase_range = range(purchase_from, purchase_to)

    rows      = stock_breakdown
    stock_val = rows.sum { |r| r[:value] }
    purchases = bill_sum(:Purchase, purchase_range) - bill_sum(:PurchaseReturn, purchase_range)

    update!(
      total_sale: bill_sum(:Sale, sale_range) - bill_sum(:SaleReturn, sale_range),
      sale_quantity: rows.sum { |r| r[:sold] },
      total_purchase: purchases,
      purchase_quantity: rows.sum { |r| r[:purchased] },
      stock_quantity: rows.sum { |r| r[:change] },
      stock_value: stock_val,
      # Effective cost of what was sold: purchases minus what remained as
      # stock (or plus what was drawn from old stock). In manufacturing mode
      # purchases are charged in full — materials were consumed in production,
      # so the computed stock change is not credited.
      total_cogs: materials_consumed? ? purchases : purchases - stock_val,
      total_expense: ExpenseEntry.where(created_at: range(expense_from, expense_to))
                                 .sum(Arel.sql('COALESCE(amount, 0) + COALESCE(credit, 0)')).to_f,
      total_salary: salary_total
    )
  end

  # Per-product detail behind the stock change, computed live from the stored
  # ranges (not snapshotted). One row per item/product key with:
  #   previous stock — all-time net purchases minus net sales BEFORE the start
  #     date (0 when the range has no start date: nothing is "previous" then),
  #   net purchased/sold quantities inside the range,
  #   closing stock — previous stock + change,
  # each valued at the product's last cost price. Previous/closing stock are
  # informational (they cancel in the profit formula — only the change is
  # charged); calculate_totals! sums the change rows, so the table always
  # reconciles with the stored totals.
  def stock_breakdown
    sale_range     = range(sale_from, sale_to)
    purchase_range = range(purchase_from, purchase_to)

    sold      = quantities_by_key(:Sale, sale_range)
    returned  = quantities_by_key(:SaleReturn, sale_range)
    bought    = quantities_by_key(:Purchase, purchase_range)
    sent_back = quantities_by_key(:PurchaseReturn, purchase_range)

    prev_sold      = previous_quantities(:Sale, sale_from)
    prev_returned  = previous_quantities(:SaleReturn, sale_from)
    prev_bought    = previous_quantities(:Purchase, purchase_from)
    prev_sent_back = previous_quantities(:PurchaseReturn, purchase_from)

    keys = sold.keys | returned.keys | bought.keys | sent_back.keys |
           prev_sold.keys | prev_returned.keys | prev_bought.keys | prev_sent_back.keys
    costs = last_cost_by_key(keys)

    keys.map do |item_id, product_id|
      key            = [item_id, product_id]
      purchased      = bought.fetch(key, 0.0) - sent_back.fetch(key, 0.0)
      sold_qty       = sold.fetch(key, 0.0) - returned.fetch(key, 0.0)
      prev_purchased = prev_bought.fetch(key, 0.0) - prev_sent_back.fetch(key, 0.0)
      prev_sold_qty  = prev_sold.fetch(key, 0.0) - prev_returned.fetch(key, 0.0)
      prev_qty       = prev_purchased - prev_sold_qty
      cost           = costs.fetch(key, 0.0)
      change         = purchased - sold_qty
      { item_id: item_id, product_id: product_id,
        prev_purchased: prev_purchased, prev_sold: prev_sold_qty,
        previous_stock: prev_qty, previous_value: prev_qty * cost,
        purchased: purchased, sold: sold_qty, change: change,
        closing_stock: prev_qty + change, closing_value: (prev_qty + change) * cost,
        last_cost: cost, value: change * cost }
    end.sort_by { |row| -row[:value].abs }
  end

  # Gross profit = sale + stock change − purchases (≡ sale − effective COGS).
  def gross_profit
    total_sale.to_f - total_cogs.to_f
  end

  # Net profit: gross profit minus the running costs (expenses, salaries and
  # the manually entered miscellaneous cost).
  def profit
    gross_profit - total_expense.to_f - total_salary.to_f - miscellaneous_amount.to_f
  end

  def profit?
    profit >= 0
  end

  def display_code
    code.presence || "PFT-#{format('%04d', id)}"
  end

  def materials_consumed?
    has_attribute?(:materials_consumed) && read_attribute(:materials_consumed)
  end

  private

  # Bill-level money total, filtered exactly like the listing pages the
  # Verify links open (bill date + bill transaction type).
  def bill_sum(type, date_range)
    VoucherQuery.sum(VoucherQuery.headers(type).map { |bills| bills.where(created_at: date_range) }, :total_bill)
  end

  # All-time quantities strictly before the given start date — the "previous"
  # side of the stock movement. With no start date the range itself already
  # covers all history, so nothing is previous.
  def previous_quantities(type, start_date)
    return {} if start_date.blank?

    before = (...start_date.beginning_of_day)
    quantities_by_key(type, before)
  end

  # Item-line quantities of the bills in the range, keyed by line identity.
  # Lines may belong to an Item (purchases in some system types) or a Product
  # (sales) — [item_id, product_id] keeps the two id spaces apart. Filtering
  # goes through the parent bill's date and type so quantities cover the same
  # bills as the money totals.
  def quantities_by_key(type, date_range)
    bill = VoucherQuery.model_for(type)
    VoucherQuery.line_model_for(type)
                .joins(bill.model_name.singular.to_sym)
                .where(bill.table_name => { kind: type.to_s, created_at: date_range })
                .group(:item_id, :product_id).sum(:quantity)
                .transform_values(&:to_f)
  end

  # Last known cost price per [item_id, product_id] key: the most recent
  # purchase line with a cost (bounded by the report's end date when one is
  # set), falling back to the item/product master record's cost column, then
  # to the cost of the item sharing the product's item type (oilstation: fuel
  # is purchased as an Item and sold through Terminal products that carry the
  # fuel's item_type_id — the terminals inherit the fuel's purchase cost).
  def last_cost_by_key(keys)
    return {} if keys.empty?

    costs = master_costs(keys)

    boundary = [sale_to, purchase_to].compact.max
    scope = PurchaseItem.where(kind: 'Purchase')
                        .where('COALESCE(cost_price, 0) > 0')
    scope = scope.where('created_at <= ?', boundary.end_of_day) if boundary

    ranked = <<~SQL
      SELECT item_id, product_id, cost_price FROM (
        SELECT item_id, product_id, cost_price,
               ROW_NUMBER() OVER (PARTITION BY item_id, product_id
                                  ORDER BY created_at DESC, id DESC) AS rn
        FROM (#{scope.to_sql}) purchase_lines
      ) ranked WHERE rn = 1
    SQL
    ActiveRecord::Base.connection.select_all(ranked).rows.each do |item_id, product_id, cost_price|
      costs[[item_id, product_id]] = cost_price.to_f
    end

    apply_item_type_cost_fallback(keys, costs, scope)
    costs
  end

  # For product keys still without a cost, use the latest purchase cost of
  # items sharing the product's item_type_id. Only fills gaps — never
  # overrides a cost found on the key itself.
  def apply_item_type_cost_fallback(keys, costs, purchase_scope)
    unresolved = keys.select { |item_id, product_id| product_id.present? && !costs.key?([item_id, product_id]) }
    return if unresolved.empty?

    product_types = Product.unscoped.where(id: unresolved.map(&:last)).pluck(:id, :item_type_id).to_h
    return if product_types.values.compact.empty?

    type_ranked = <<~SQL
      SELECT item_type_id, cost_price FROM (
        SELECT items.item_type_id, purchase_lines.cost_price,
               ROW_NUMBER() OVER (PARTITION BY items.item_type_id
                                  ORDER BY purchase_lines.created_at DESC, purchase_lines.id DESC) AS rn
        FROM (#{purchase_scope.to_sql}) purchase_lines
        JOIN items ON items.id = purchase_lines.item_id
      ) ranked WHERE rn = 1
    SQL
    type_costs = ActiveRecord::Base.connection.select_all(type_ranked).rows.to_h

    unresolved.each do |item_id, product_id|
      cost = type_costs[product_types[product_id]]
      costs[[item_id, product_id]] = cost.to_f if cost
    end
  end

  def master_costs(keys)
    costs = {}
    item_ids    = keys.map(&:first).compact.uniq
    product_ids = keys.map(&:last).compact.uniq

    if item_ids.any? && Item.column_names.include?('cost')
      Item.unscoped.where(id: item_ids).pluck(:id, :cost).each do |id, cost|
        costs[[id, nil]] = cost.to_f if cost.to_f.positive?
      end
    end
    if product_ids.any? && Product.column_names.include?('cost')
      Product.unscoped.where(id: product_ids).pluck(:id, :cost).each do |id, cost|
        costs[[nil, id]] = cost.to_f if cost.to_f.positive?
      end
    end
    costs
  end

  # Salary range is optional (v1 forms don't submit it) — no salaries counted
  # when no date is set at all.
  def salary_total
    salary_range = range(salary_from, salary_to)
    return 0.0 if salary_range.nil?

    Salary.where(created_at: salary_range)
          .sum(Salary.booked_amount_sql).to_f
  end

  # A missing boundary makes the range open on that side: only an end date
  # means "all data up to that date", only a start date means "everything from
  # that date on". Returns nil when neither date is set.
  def range(from, to)
    return nil if from.blank? && to.blank?
    return (from.beginning_of_day..) if to.blank?
    return (..to.end_of_day) if from.blank?

    from.beginning_of_day..to.end_of_day
  end

  def ranges_must_have_a_date
    { sale: [sale_from, sale_to], purchase: [purchase_from, purchase_to],
      expense: [expense_from, expense_to] }.each do |label, (from, to)|
      next if from.present? || to.present?

      errors.add(:base, "#{label.to_s.titleize} range needs a 'from' or a 'to' date")
    end
  end

  def ranges_must_be_ordered
    { sale: [sale_from, sale_to], purchase: [purchase_from, purchase_to],
      expense: [expense_from, expense_to], salary: [salary_from, salary_to] }.each do |label, (from, to)|
      next if from.blank? || to.blank?

      errors.add(:base, "#{label.to_s.titleize} 'from' date must be on or before the 'to' date") if from > to
    end
  end
end
