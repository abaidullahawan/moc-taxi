module ProfitReportsHelper
  def save_data_create
    @profit_report.update(report_totals(@profit_report))
  end

  def report_calculation
    @data = []
    @profit_reports.each do |report|
      totals = report_totals(report)
      @data.push(total_sale: totals[:total_sale], total_purchase: totals[:total_purchase],
                 total_expense: totals[:total_expense],
                 invest_debit: totals[:total_investment_debit], invest_credit: totals[:total_investment_credit],
                 loan_debit: totals[:total_loan_debit], loan_credit: totals[:total_loan_credit])
    end
  end

  private

  def report_totals(report)
    {
      total_sale: ranged_sum(VoucherQuery.lines, report.sale_from, report.sale_to, :total_sale_price),
      total_purchase: ranged_sum(VoucherQuery.lines, report.purchase_from, report.purchase_to, :total_cost_price),
      total_expense: ranged_sum(Expense, report.expense_from, report.expense_to, :expense),
      total_investment_debit: ranged_sum(Investment, report.investment_from, report.investment_to, :debit),
      total_investment_credit: ranged_sum(Investment, report.investment_from, report.investment_to, :credit),
      total_loan_debit: ranged_sum(Loan, report.loan_from, report.loan_to, :debit),
      total_loan_credit: ranged_sum(Loan, report.loan_from, report.loan_to, :credit)
    }
  end

  # Date boundaries are optional: only an end date means "all data up to that
  # date", only a start date means "everything from that date on", and a range
  # with no dates at all sums nothing. `scope` is a relation or a list of them
  # (every invoice line table).
  def ranged_sum(scope, from, to, column)
    return 0 if from.blank? && to.blank?

    range =
      if to.blank?
        from.beginning_of_day..
      elsif from.blank?
        ..to.end_of_day
      else
        from.beginning_of_day..to.end_of_day
      end
    (scope.is_a?(Array) ? scope : [scope]).sum { |rel| rel.where(created_at: range).sum(column) }
  end
end
