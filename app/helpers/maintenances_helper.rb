module MaintenancesHelper
    def get_data_for_maintenance_csv
		temp=[]
		@maintenances.each do |maintenance|
            first = maintenance.staff_name
			second = maintenance.item
			third = maintenance.range
			fourth = maintenance.product_change
			fifth = maintenance.comment
			sixth = maintenance.debit.to_f.positive? ? maintenance.debit.to_f : ''
			seventh = maintenance.created_at.strftime('%d-%m-%y')

			temp.push([first, second, third, fourth, fifth, sixth, seventh])
		end
		return temp
	end

  def sorted_data
    @sorted_data = []
    @maintenances.each do |d|
      @sorted_data << {
                        staff_name: d.staff_name,
                        item: d.item,
                        range: d.range,
                        product_change: d.product_change,
                        comment: d.comment,
                        payment: d.debit.to_f.positive? ? d.debit.to_f : '',
                        date: d.created_at.strftime("%d-%m-%y")
                       }
    end
  end
end
