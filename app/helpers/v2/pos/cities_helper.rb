module V2::Pos::CitiesHelper
	CITY_CONTACT_TYPE_LABELS = {
		'SysUser' => 'Sys Users',
		'Staff' => 'Staff',
		'Lead' => 'Leads',
		'Sale' => 'Sales',
		'Purchase' => 'Purchases',
		'SaleReturn' => 'Sale returns',
		'PurchaseReturn' => 'Purchase returns',
		'PurchaseSaleDetail' => 'Orders / Sales'
	}.freeze

	# Icon and accent for each contact type's tile on the city detail page.
	CITY_CONTACT_TYPE_STYLES = {
		'SysUser' => { icon: 'fa-user-gear', tone: 'accent' },
		'Staff' => { icon: 'fa-user-tie', tone: 'teal' },
		'Lead' => { icon: 'fa-user-plus', tone: 'amber' },
		'Sale' => { icon: 'fa-receipt', tone: 'rose' },
		'Purchase' => { icon: 'fa-cart-shopping', tone: 'teal' },
		'SaleReturn' => { icon: 'fa-rotate-left', tone: 'rose' },
		'PurchaseReturn' => { icon: 'fa-rotate-left', tone: 'teal' },
		'PurchaseSaleDetail' => { icon: 'fa-receipt', tone: 'rose' }
	}.freeze

	def city_contact_type_label(type)
		CITY_CONTACT_TYPE_LABELS[type] || type.to_s.humanize
	end

	def city_contact_type_style(type)
		CITY_CONTACT_TYPE_STYLES[type] || { icon: 'fa-circle-dot', tone: 'accent' }
	end

	def city_contact_index_path(type, city_id)
		case type
		when 'SysUser'
			v2_route("v2_#{@pos_setting_sys_type_downcase}_sys_users_path", 'q[contact_city_id_eq]': city_id)
		when 'Staff'
			v2_route("v2_#{@pos_setting_sys_type_downcase}_staffs_path", 'q[contact_city_id_eq]': city_id)
		when 'Lead'
			v2_route("v2_#{@pos_setting_sys_type_downcase}_leads_path", 'q[contact_city_id_eq]': city_id)
		when 'Sale', 'Purchase', 'SaleReturn', 'PurchaseReturn'
			resource = VoucherRoutingHelper::VOUCHER_RESOURCES.fetch(type).pluralize
			v2_route("v2_#{@pos_setting_sys_type_downcase}_#{resource}_path", 'q[contacts_city_id_eq]': city_id)
		end
	rescue StandardError
		nil
	end

	def sorted_city_contact_types(counts_by_type)
		ordered = City::CONTACT_TYPE_ORDER.select { |type| counts_by_type.key?(type) }
		others = counts_by_type.keys - ordered
		ordered + others.sort
	end

	def get_data_for_cities_csv
		temp=[]
		@cities.each do |city|
			first=city.id
			second=city.title
			third=city.comment
			temp.push([first, second, third])
		end
		return temp
	end

	def get_data_for_user_groups_csv
		temp=[]
		@user_groups.each do |user_group|
			first = user_group.id
			second = user_group.title
			third = user_group.comment
			temp.push([first, second, third])
		end
		return temp
	end

	def sort_pdfs_data
		@sorted_data = []
		@q.result.each do |city|
			@sorted_data << {
												id:city&.id,
												title:city&.title,
												comment: city&.comment
												}
		end
	end	  	
end
