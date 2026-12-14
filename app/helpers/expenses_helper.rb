module ExpensesHelper
  def get_data_for_expenses_csv
		temp=[]
		@expenses.each do |d|
			first = d.id
      second = d.expense_entries.joins(:expense_type).group(:expense_type).sum(:amount).map{ |d| d.first.title.to_s + ':' + d.last.to_s }
      third = d.expense.to_f.round(2)
      forth = d.credit.to_f.round(2)
      fifth = Account.where(id: d.expense_entries.distinct.pluck(:account_id)).pluck(:title).to_s
      sixth = d.comment
      seventh = d.expense_entries.distinct.pluck(:comment)
      eight = d.created_at.strftime('%d%b%y') != d.updated_at.strftime('%d%b%y') ? d.updated_at.strftime("%d%b%y at %H:%M%p") : d.created_at.strftime("%d%b%y at %H:%M%p")
			temp.push([first, second, third, forth, fifth, sixth, seventh, eight])
		end
    temp.push([nil, 'Total:', @expense_payment_total, nil, nil, nil, nil])

		return temp
	end

  def sort_logs_data
    created_by_ids = current_user.created_by_ids_list_to_view
    @all_users = User.where('company_type=? or created_by_id=?', current_user.company_type, created_by_ids).pluck(:id, :name)
    @sorted_data = []
    @q.result.each do |d|
      @sorted_data << {
                        event: d.event,
												user: @all_users.to_h[d&.whodunnit.to_i],
												date: d.created_at.strftime("%d-%m-%y"),
												id: d.item ? d.item&.expense&.id : d&.changeset&.try(:[], 'expense_id')&.compact&.first.to_i ,
												account: d.item&.account&.title,
                        type: d.item&.expense_type&.title,
												debit_1: d&.changeset&.try(:[], 'amount')&.first.to_i,
												debit_2: d&.changeset&.try(:[], 'amount')&.last.to_i,
												credit_1: d&.changeset&.try(:[], 'credit')&.first.to_i,
												credit_2: d&.changeset&.try(:[], 'credit')&.last.to_i,
                        summary_1: d&.changeset&.try(:[], 'comment')&.first,
												summary_2: d&.changeset&.try(:[], 'comment')&.last
                       }
    end
  end
end
