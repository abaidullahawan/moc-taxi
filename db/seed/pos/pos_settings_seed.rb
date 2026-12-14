ActiveRecord::Base.establish_connection "#{Rails.env}".to_sym
all_db_configs = Rails.configuration.database_configuration.select{|dbs| dbs.include?(Rails.env + '_')}
all_db_configs.each do |db_block, db_config|
  company_name = db_block.split(Rails.env + '_')[1]
  puts "---------------------------------------------"
  puts company_name
  puts "---------------------------------------------"
  all_db_configs = Rails.configuration.database_configuration.select{|dbs| dbs.include?(Rails.env + '_')}
  db_config=all_db_configs[Rails.env+'_'+company_name]
  ActiveRecord::Base.establish_connection "#{Rails.env}_#{company_name}".to_sym


	PosSetting.last.update(
		custom_pagination: {
			items: 25,
			cities: 25,
			staffs: 25,
			accounts: 25,
			countries: 25,
			sys_users: 25,
			item_types: 25,
			user_types: 25,
			departments: 25,
			user_groups: 25,
			account_types: 25,
			item_categories: 25,
			item_sub_categories: 25,
			csv_templates: 25,
			pdf_templates: 25,
			pdf_template_elements: 25,
			keepr_accounts: 25,
			keepr_journals: 25,
			product_categories: 25,
			product_stocks: 25,
			reports: 25,
			users: 25,
		}
	)
	
end