# frozen_string_literal: true

# The Product Report's figures, worked out once for the page
# (reports/_all_product_report) and its PDF (reports/product_report.pdf), so
# the two cannot drift apart. The PDF used to be a separate v1 copy that
# subtracted every discount twice and left the sale returns out.
#
# Reads what ReportsController#product_report sets: @total_all / @total_return
# (one row of sums each: quantity, cost, sale, discount[, gst]) and the period's
# other costs (@investment, @expense, @salary, @advance, @purchase_raw,
# @carried_losses).
module ProductReportHelper
  # Without +sums+, the report's own period. With them (a
  # ReportsController#product_report_sums hash), that period: the controller
  # passes a whole month's sums for its "Add loss to <month> expense" line.
  def product_report_figures(sums = nil)
    sums ||= { total_all: @total_all, total_return: @total_return, investment: @investment,
               expense: @expense, salary: @salary, advance: @advance, purchase_raw: @purchase_raw,
               carried_losses: @carried_losses }
    total = sums[:total_all]&.first
    returns_total = sums[:total_return]&.first

    # s_* are the sales alone, r_* the sale returns alone (both as positive
    # sums); the t_* totals are sales less returns in every column, so the
    # Total row is exactly its Sales row less its Returns row.
    s_qty, s_cost, s_sale, s_disc = (0..3).map { |i| total&.[](i).to_f }
    r_qty, r_cost, r_sale, r_disc = (0..3).map { |i| returns_total&.[](i).to_f }

    # `total.fourth` is the lines' discounts with each line's share of its
    # bill's (BillDiscountShare), so the bill discounts are already in it and
    # nothing is added on top.
    t_discount = (s_disc - r_disc).round(2)
    # Returns net of their own discount, as each return row's Net sale shows.
    t_returns  = (r_sale - r_disc).round(2)
    t_cost     = (s_cost - r_cost).round(2)
    t_sale     = (s_sale - r_sale).round(2)
    t_net      = (t_sale - t_discount).round(2)
    t_profit   = (t_net - t_cost).round(2)
    # The profit the returned goods had carried, which the returns took back.
    t_return_profit = (t_returns - r_cost).round(2)
    t_sale_profit   = (s_sale - s_disc - s_cost).round(2)

    s_gst = total&.[](4).to_f
    r_gst = returns_total&.[](4).to_f
    t_gst = (s_gst - r_gst).round(2)

    # The old report's flow: the Total row (the sales), then the Returns line,
    # Investment, Expense and Salary taken off its profit, then the net profit
    # (t_profit is the profit with the returns off, for the Profit card).
    # Salary is one line, salaries paid plus advances paid, as the old report
    # showed it: shops that pay staff through Pay Advance alone read a
    # separate "Advance" line with "Salary 0.00" as missing salary. @advance
    # leaves out the advance a Pay Salary deducts (Salary.advance_paid_sql),
    # so nothing is counted twice. Raw material purchases, which the old
    # report never deducted, show only when there are some.
    #
    # A previous month's loss added to this period's expense (CarriedLoss,
    # the button under the totals) comes right after Expense, as
    # "Loss from October 2026". It is a report line, not an Expense, so the
    # Expense figure itself is the expense entries alone.
    costs = [['Investment', sums[:investment]], ['Expense', sums[:expense]]]
    costs += Array(sums[:carried_losses]).map { |loss| [loss.label, loss.amount] }
    costs << ['Salary', sums[:salary].to_f + sums[:advance].to_f]
    costs << ['Raw material purchase', sums[:purchase_raw]] if sums[:purchase_raw].to_f.nonzero?
    costs = costs.map { |label, value| [label, value.to_f.round(2)] }
    t_costs = costs.sum(&:last).round(2)
    t_net_profit = (t_profit - t_costs).round(2)

    {
      s_qty: s_qty, s_cost: s_cost, s_sale: s_sale, s_disc: s_disc, s_gst: s_gst,
      s_net: (s_sale - s_disc).round(2),
      r_qty: r_qty, r_cost: r_cost, r_sale: r_sale, r_disc: r_disc, r_gst: r_gst,
      t_qty: s_qty - r_qty, t_cost: t_cost, t_sale: t_sale, t_discount: t_discount,
      t_returns: t_returns, t_net: t_net, t_profit: t_profit, t_gst: t_gst,
      t_return_profit: t_return_profit, t_sale_profit: t_sale_profit,
      costs: costs, t_costs: t_costs, t_net_profit: t_net_profit,
      t_net_profit_with_gst: (t_net_profit + t_gst).round(2), shares: product_report_shares(t_net_profit)
    }
  end

  # "Net profit" or "Net loss", by the figure's sign.
  def product_report_result_label(amount)
    amount.to_f.negative? ? 'Net loss' : 'Net profit'
  end

  # The Total row under the products: the sales alone, before returns. The
  # Returns line comes under it, with Investment, Expense and Salary, as one
  # more thing taken off. Quantity, cost, sale, discount, net sale, profit, GST.
  def product_report_sales_cells(fig)
    fig.values_at(:s_qty, :s_cost, :s_sale, :s_disc, :s_net, :t_sale_profit, :s_gst).map { |v| v.to_f.round(2) }
  end

  # The Returns line under the Total, in the same columns, every figure as a
  # minus.
  def product_report_return_cells(fig)
    fig.values_at(:r_qty, :r_cost, :r_sale, :r_disc, :t_returns, :t_return_profit, :r_gst)
       .map { |v| (0 - v.to_f).round(2) }
  end

  def product_report_returns?(fig)
    fig[:r_qty].to_f.nonzero? || fig[:r_sale].to_f.nonzero?
  end

  # The note under a net profit row, naming the lines taken off the Total's
  # profit: "Profit after returns, investment, expense and salary". A carried
  # loss is named "previous month's loss" (its label's month would come out
  # as "october 2026").
  def product_report_net_note(costs, returns:)
    parts = (returns ? ['returns'] : []) +
            costs.map { |label, _| label.start_with?(CarriedLoss::LABEL_PREFIX) ? "previous month's loss" : label.downcase }
    "Profit after #{parts.to_sentence(last_word_connector: ' and ', two_words_connector: ' and ')}"
  end

  # "73,688.47 profit" or "47,226.82 loss".
  def product_report_result_text(amount)
    "#{number_with_precision(amount.to_f.abs.round(2), precision: 2, delimiter: ',')} " \
      "#{amount.to_f.negative? ? 'loss' : 'profit'}"
  end

  private

  # A company can split its net profit by set fractions (pos_settings
  # extra_settings 'profit_percentages', e.g. ["0.5", "0.5"]).
  def product_report_shares(net_profit)
    Array(@pos_setting&.extra_settings&.try(:[], 'profit_percentages'))
      .map { |p| [p, (net_profit * p.to_f).round(2)] }
  end
end
