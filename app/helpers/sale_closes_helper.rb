module SaleClosesHelper
	def get_data_for_sale_close_csv
		temp=[]
		@q.result.each do |sl|
			first = sl.title
			second = sl.credit
			third = sl.debit
			forth = sl.balance
			fifth = sl.account&.title
			sixth = sl.comment
			seventh = sl.created_at&.strftime('%d-%m-%y')

			temp.push([first, second, third, forth, fifth, sixth, seventh])
		end
		return temp
	end

  def sorted_data
    @sorted_data = []
    @q.result.each do |d|
      @sorted_data << {
												id: d.id,
												title: d.title,
                        debit: d.debit.to_i,
												credit: d.credit.to_i,
												balance: d.balance.to_i,
												account: d.account&.title,
												comment: d.comment,
												date: d.created_at.strftime("%d-%m-%y")
                       }
    end
  end

end