module MaintenancesHelper
    def get_data_for_maintenance_csv
		temp=[]
		@maintenances.each do |maintenance|
            first = maintenance.staff_name
			second = maintenance.item
			third = maintenance.range
			fourth = maintenance.product_change
			fifth = maintenance.comment
			sixth = maintenance.created_at.strftime('%d-%m-%y')

			temp.push([first, second, third, fourth, fifth, sixith])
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
                        date: d.created_at.strftime("%d-%m-%y")
                       }
    end
  end
end
