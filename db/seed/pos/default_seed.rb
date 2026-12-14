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
      accounts: 25,
      account_types: 25,
      cities: 25,
      client_statuses: 25,
      countries: 25,
      csv_templates: 25,
      deal_types: 25,
      departments: 25,
      expense_types: 25,
      expense_vouchers: 25,
      expenses: 25,
      follow_ups: 25,
      item_categories: 25,
      item_sub_categories: 25,
      item_types: 25,
      items: 25,
      keepr_accounts: 25,
      keepr_journals: 25,
      lead_projects: 25,
      lead_sources: 25,
      lead_statuses: 25,
      leads: 25,
      ledger_books: 25,
      logs: 25,
      payments: 25,
      pdf_template_elements: 25,
      pdf_templates: 25,
      product_categories: 25,
      product_stocks: 25,
      product_sub_categories: 25,
      products: 25,
      reports: 25,
      staffs: 25,
      sys_users: 25,
      task_types: 25,
      team_members: 25,
      user_groups: 25,
      user_types: 25,
      users: 25,
      contract_types: 25,
      contracts: 25,
      purchases: 25,
      sales_invoices: 25,
      pools: 25,
    }
  )

  # Task types aligned with FollowUp task_type enum (create if missing)
  [
    { code: 'to_do', title: 'to do' },
    { code: 'call', title: 'Call' },
    { code: 'email', title: 'Email' },
    { code: 'visit', title: 'Visit' },
    { code: 'meet_up', title: 'Meet Up' }
  ].each do |attrs|
    tt = TaskType.find_or_initialize_by(code: attrs[:code])
    tt.title = attrs[:title]
    tt.save! if tt.changed? || tt.new_record?
  end

  #---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
  # CRM / v2 Leads — reference tables + PosSetting.extra_settings (legacy /crms dropdowns)
  # Matches Crm Settings: Deal Types, Task Types, Lead Statuses, Lead Sources, Lead Projects, Client Statuses
  #---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
  crm_deal_types = ['Transfer', 'Seller Free', 'Fresh Booking']
  crm_lead_sources = [
    'WhatsApp', 'YouTube', 'Website', 'Facebook', 'Google Ads', 'instagram', 'Tiktok',
    'Reference', 'walking client', 'event', 'Others'
  ]
  crm_categories = [
    'Residential-Plot', 'Residential-House', 'Residential-Apartment', 'Residential-Townhouse', 'Residential-Villa',
    'Residential-Duplex', 'Residential-Triplex', 'Residential-Quadruplex', 'Residential-Penthouse', 'Residential-File',
    'Commercial-Plot', 'Commercial-Shop', 'Commercial-Office', 'Commercial-Mall', 'Commercial-File', 'Commercial-Plaza',
    'Commercial-Warehouse', 'Rental-Shop', 'Rental-Office', 'Rental-Apartment', 'Rental-House', 'Rental-Plaza'
  ]
  crm_deal_statuses = [
    'New Lead', 'Power Off', 'Not Reachable', 'Attended', 'Not Attended',
    'Follow Up', 'Dead', 'Token', 'Visit', 'Converted'
  ]
  crm_lead_projects = [
    'Lahore Smart City', 'DHA Lahore PH7 P', 'DHA Lahore PH7 Q', 'DHA Lahore', 'DHA Quetta', 'DHA Islamabad',
    'DHA Peshawar', 'DHA Multan', 'DHA Gujranwala', 'DHA Bahawalpur', 'W Tower', 'CDC Residencia', 'Urban City',
    'Etihad Town', 'Alkabir Town', 'Dawood Housing 1', 'Dawood Housing 2', 'Lahore meadows City', 'Ks Homes', 'Other'
  ]
  crm_client_statuses = ['Cold Lead', 'Warm Lead', 'Hot Lead']

  crm_deal_types.each do |title|
    DealType.find_or_initialize_by(title: title).tap { |r| r.code ||= title.parameterize(separator: '_') }.save!
  end

  crm_lead_sources.each do |title|
    LeadSource.find_or_initialize_by(title: title).tap { |r| r.code ||= title.parameterize(separator: '_') }.save!
  end

  crm_deal_statuses.each do |title|
    LeadStatus.find_or_initialize_by(title: title).tap { |r| r.code ||= title.parameterize(separator: '_') }.save!
  end

  crm_lead_projects.each do |title|
    LeadProject.find_or_initialize_by(title: title).tap { |r| r.code ||= title.parameterize(separator: '_') }.save!
  end

  crm_client_statuses.each do |title|
    ClientStatus.find_or_initialize_by(title: title).tap { |r| r.code ||= title.parameterize(separator: '_') }.save!
  end


  # Idempotent seed for contract types (DMS).
  [
    %w[employment Employment],
    %w[nda Non-disclosure],
    %w[vendor Vendor],
    %w[service Service],
    %w[other Other]
  ].each_with_index do |(code, name), i|
    ContractType.find_or_initialize_by(code: code).tap do |t|
      t.name = name
      t.position = i
      t.save!
    end
  end

  #---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
  #---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
  #---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
  #Table Data Deleted All
  #---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
  #---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
  #---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
  Country.delete_all
  City.delete_all
  #---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
  #---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
  #---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
  #Pakistan Cities
  #---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
  #---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
  #---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
  pakistan_cities = [
    { title: "Karachi", code: "KHI", comment: "Known as the City of Lights, Karachi is Pakistan's largest city and economic hub." },
    { title: "Lahore", code: "LHR",comment: "The heart of Pakistan, Lahore is famous for its vibrant culture and historical sites." },
    { title: "Faisalabad", code: "FSD",comment: "Often referred to as the Manchester of Pakistan, Faisalabad is a major industrial center." },
    { title: "Rawalpindi", code: "RPD",comment: "A bustling city adjacent to Islamabad, known for its lively bazaars." },
    { title: "Multan", comment: "City of Saints, Multan is known for its ancient shrines and rich history." },
    { title: "Peshawar", comment: "One of the oldest cities in Asia, rich in culture and history." },
    { title: "Islamabad", comment: "The capital city, known for its greenery, modern infrastructure, and Margalla Hills." },
    { title: "Quetta", comment: "Known as the Fruit Garden of Pakistan, famous for its unique Pashtun culture." },
    { title: "Sargodha", comment: "An agricultural city, especially known for its citrus production." },
    { title: "Sialkot", comment: "A major industrial city, famous for sports goods production and exports." },
    { title: "Bahawalpur", comment: "Famous for its palaces, forts, and deserts." },
    { title: "Sukkur", comment: "Located on the banks of the Indus River, known for its historical sites." },
    { title: "Gujranwala", comment: "Known for its energetic people and major contributions to the industrial sector." },
    { title: "Sheikhupura", comment: "Home to many historical sites and a major agricultural center." },
    { title: "Mardan", comment: "A city with a rich history and archaeological sites." },
    { title: "Kasur", comment: "Known for its shrines and historical importance." },
    { title: "Dera Ghazi Khan", comment: "An important agricultural and industrial city in Punjab." },
    { title: "Okara", comment: "Known for its military dairy farms and agriculture." },
    { title: "Nawabshah", comment: "An important agricultural and industrial center in Sindh." },
    { title: "Mingora", comment: "A popular tourist destination in the Swat Valley." },
    { title: "Mirpur Khas", comment: "Known for mangoes and a significant Sindhi cultural hub." },
    { title: "Chiniot", comment: "Famous for its traditional woodwork and furniture industry." },
    { title: "Kamoke", comment: "Known for rice production and trade." },
    { title: "Burewala", comment: "An agricultural city in Punjab, with a focus on cotton production." },
    { title: "Jhelum", comment: "Known for its soldiers and the nearby Mangla Dam." },
    { title: "Sadiqabad", comment: "An important city in southern Punjab, close to the Sindh border." },
    { title: "Kohat", comment: "A city with rich history and diverse culture." },
    { title: "Rahim Yar Khan", comment: "A major city in southern Punjab with a mix of cultures." },
    { title: "Abbottabad", comment: "A picturesque city surrounded by hills, known for its pleasant climate." },
    { title: "Vehari", comment: "A city with significant cotton and wheat production." },
    { title: "Tando Allahyar", comment: "An agricultural city in Sindh, known for sugarcane production." },
    { title: "Khuzdar", comment: "A city in Balochistan, known for its mountainous terrain." },
    { title: "Jhang", comment: "Known for its cultural heritage and the story of Heer Ranjha." },
    { title: "Gujrat", comment: "Famous for pottery, ceramics, and other handicrafts." },
    { title: "Larkana", comment: "Known as the birthplace of the Bhutto family, with historical significance." },
    { title: "Chaman", comment: "A border city with a significant Pashtun population." },
    { title: "Dera Ismail Khan", comment: "Known for its agricultural production, especially dates." },
    { title: "Attock", comment: "Known for its historical significance and the nearby Attock Fort." },
    { title: "Muzaffargarh", comment: "A city in Punjab known for its agriculture." },
    { title: "Kandhkot", comment: "A city in Sindh, primarily agricultural." },
    { title: "Chakwal", comment: "Known for its mineral resources and agricultural contributions." },
    { title: "Mandi Bahauddin", comment: "A city known for its agricultural land." },
    { title: "Hafizabad", comment: "Famous for its rice production." },
    { title: "Kotri", comment: "An industrial city in Sindh, located on the banks of the Indus." },
    { title: "Sahiwal", comment: "Known for its cattle breed and agricultural contributions." },
    { title: "Tando Adam", comment: "A town in Sindh known for agriculture and local culture." },
    { title: "Jacobabad", comment: "One of the hottest cities, known for its extreme summer temperatures." },
    { title: "Shikarpur", comment: "Known for its historic buildings and Sindhi culture." },
    { title: "Dadu", comment: "An agricultural town in Sindh with a rich culture." },
    { title: "Khairpur", comment: "Famous for its dates and historical sites." },
    { title: "Mansehra", comment: "A city with beautiful landscapes and popular tourist spots." },
    { title: "Charsadda", comment: "A city with historical significance in Khyber Pakhtunkhwa." },
    { title: "Mianwali", comment: "Known for its people and contribution to the armed forces." }
  ]
  pakistan_cities.each do |city|
    City.create!(title: city[:title], comment: city[:comment])
  end
  #---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
  #---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
  #---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
  #Countries
  #---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
  #---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
  #---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
  # List of all cities in Pakistan with a title and comment

  # List of all cuntries in the world with a title and comment

  require 'countries'
  ISO3166::Country.all.each do |country|
    Country.find_or_create_by!(
      title: country.iso_long_name,
      code: country.alpha2,
      comment: "Country in #{country.subregion || country.region || 'Unknown region'}"
    )
  end
  #---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
  #---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
  #---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------

end

