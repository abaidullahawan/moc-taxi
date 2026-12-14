# frozen_string_literal: true

# PROJECT Helper
module ProjectsHelper

  def sorted_project_show_data
	# order_total = @purchase_sale_detail.purchase_sale_items&.pluck('purchase_sale_items.size_9').compact&.map(&:to_f).sum
    @sorted_data = []
      @sorted_data << {
                        name: @project.name,
						date: @project.created_at&.strftime("%d-%b-%y at %I:%M %p"),
                            expenses: @project.project_expenses.map { |exp_i|
                            {
                                expense_type: exp_i.project_expense_type,
                                expense_amount: exp_i.amount
                            }
                            }
                       }
  end
end