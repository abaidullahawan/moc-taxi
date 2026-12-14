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
  

  #---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
  #---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
  #---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
  #CSVs
  #---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
  #---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
  #---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------



  csv_templates = [
    # Cities
    { title: "Csv Template for Cities index", table_name: "cities", method_name: "index", header: "{id:'Reg #', code:'Code', title:'Title', comment: 'Comment'}" },
    { title: "Csv Template for Cities show", table_name: "cities", method_name: "show", header: "{id:'Reg #', code:'Code', title:'Title', comment: 'Comment'}" },

    # Departments
    { title: "Csv Template for Departments index", table_name: "departments", method_name: "index", header: "{id:'Reg #', code:'Code', title:'Title', comment: 'Comment'}" },
    { title: "Csv Template for Departments show", table_name: "departments", method_name: "show", header: "{id:'Reg #', code:'Code', title:'Title', comment: 'Comment'}" },

    # Product Categories
    { title: "Csv Template for Product Categories index", table_name: "product_categories", method_name: "index", header: "{id:'Reg #', code:'Code', title:'Title', comment: 'Comment'}" },
    { title: "Csv Template for Product Categories show", table_name: "product_categories", method_name: "show", header: "{id:'Reg #', code:'Code', title:'Title', comment: 'Comment'}" },

    # Product Sub Categories
    { title: "Csv Template for Product Sub Categories index", table_name: "product_sub_categories", method_name: "index", header: "{id:'Reg #', code:'Code', title:'Title', comment: 'Comment'}" },
    { title: "Csv Template for Product Sub Categories show", table_name: "product_sub_categories", method_name: "show", header: "{id:'Reg #', code:'Code', title:'Title', comment: 'Comment'}" },

    # Pdf Templates
    { title: "Csv Template for PdfTemplates index", table_name: "pdf_templates", method_name: "index",
      instruction: "This template is used to export pdf templates list in CSV format.",
      extra_settings: { include_headers: true, encoding: "UTF-8" }.to_json,
      default_content: "ID, Code, Title, Comment, Bank Name, Balance",
      header: "{id:'Reg #', code:'Code', title:'Title', comment:'Comment', method_name:'Method', table_name:'Table', instruction:'Instruction', extra_settings:'Extra Settings', default_content:'Default Content'}"
    },
    { title: "Csv Template for PdfTemplates show", table_name: "pdf_templates", method_name: "show",
      instruction: "This template is used to export a single pdf templates details in CSV format.",
      extra_settings: { include_headers: true, encoding: "UTF-8" }.to_json,
      default_content: "ID, Code, Title, Comment, Bank Name, Balance",
      header: "{id:'Reg #', code:'Code', title:'Title', comment:'Comment', method_name:'Method', table_name:'Table', instruction:'Instruction', extra_settings:'Extra Settings', default_content:'Default Content'}"
    },

    # CSV Templates
    { title: "Csv Template for CsvTemplates index", table_name: "csv_templates", method_name: "index",
      instruction: "This template is used to export csv templates list in CSV format.",
      extra_settings: { include_headers: true, encoding: "UTF-8" }.to_json,
      default_content: "ID, Code, Title, Comment, Bank Name, Balance",
      header: "{id:'Reg #', code:'Code', title:'Title', comment:'Comment', method_name:'Method', table_name:'Table', instruction:'Instruction', extra_settings:'Extra Settings', default_content:'Default Content'}"
    },
    { title: "Csv Template for CsvTemplates show", table_name: "csv_templates", method_name: "show",
      instruction: "This template is used to export a single csv template details in CSV format.",
      extra_settings: { include_headers: true, encoding: "UTF-8" }.to_json,
      default_content: "ID, Code, Title, Comment, Bank Name, Balance",
      header: "{id:'Reg #', code:'Code', title:'Title', comment:'Comment', method_name:'Method', table_name:'Table', instruction:'Instruction', extra_settings:'Extra Settings', default_content:'Default Content'}"
    },

    # Reports
    { title: "Csv Template for Reports index", table_name: "reports", method_name: "index",
      instruction: "This template is used to export reports list in CSV format.",
      extra_settings: { include_headers: true, encoding: "UTF-8" }.to_json,
      default_content: "ID, Code, Title, Description, Link, Report Model, Extra JSON",
      header: "{id:'Reg #', code:'Code', title:'Title', description:'Description', link:'Link', report_model:'Report Model', extra_json:'Extra JSON'}"
    },
    { title: "Csv Template for Reports show", table_name: "reports", method_name: "show",
      instruction: "This template is used to export a single report details in CSV format.",
      extra_settings: { include_headers: true, encoding: "UTF-8" }.to_json,
      default_content: "ID, Code, Title, Description, Link, Report Model, Extra JSON",
      header: "{id:'Reg #', code:'Code', title:'Title', description:'Description', link:'Link', report_model:'Report Model', extra_json:'Extra JSON'}"
    },

    # PdfTemplateElements
    { title: "Csv Template for PdfTemplateElements index", table_name: "pdf_template_elements", method_name: "index",
      instruction: "This template is used to export PdfTemplateElements list in CSV format.",
      extra_settings: { include_headers: true, encoding: "UTF-8" }.to_json,
      default_content: "ID, Code, Title, PDF Template, Comment, Content",
      header: "{id:'ID', code:'Code', title:'Title', pdf_template_id:'PDF Template', comment:'Comment', content:'Content'}"
    },
    { title: "Csv Template for PdfTemplateElements show", table_name: "pdf_template_elements", method_name: "show",
      instruction: "This template is used to export a single PdfTemplateElement details in CSV format.",
      extra_settings: { include_headers: true, encoding: "UTF-8" }.to_json,
      default_content: "ID, Code, Title, PDF Template, Comment, Content",
      header: "{id:'ID', code:'Code', title:'Title', pdf_template_id:'PDF Template', comment:'Comment', content:'Content'}"
    },

    # Accounts
    { title: "Csv Template for Accounts index", table_name: "accounts", method_name: "index",
      instruction: "This template is used to export Accounts list in CSV format.",
      extra_settings: { include_headers: true, encoding: "UTF-8" }.to_json,
      default_content: "ID, Code, Title, Bank Name, IBAN Number, Amount, Comment, User, Default Account",
      header: "{id:'ID', code:'Code', title:'Title', bank_name:'Bank Name', iban_number:'IBAN Number', amount:'Amount', comment:'Comment', user_id:'User', default_account:'Default Account', chart_of_account_id:'Chart of Account'}"
    },
    { title: "Csv Template for Accounts show", table_name: "accounts", method_name: "show",
      instruction: "This template is used to export a single Account details in CSV format.",
      extra_settings: { include_headers: true, encoding: "UTF-8" }.to_json,
      default_content: "ID, Code, Title, Bank Name, IBAN Number, Amount, Comment, User, Default Account",
      header: "{id:'ID', code:'Code', title:'Title', bank_name:'Bank Name', iban_number:'IBAN Number', amount:'Amount', comment:'Comment', user_id:'User', default_account:'Default Account', chart_of_account_id:'Chart of Account'}"
    },

    # Users
    { title: "Csv Template for Users index", table_name: "users", method_name: "index",
      instruction: "This template is used to export Users list in CSV format.",
      extra_settings: { include_headers: true, encoding: "UTF-8" }.to_json,
      default_content: "ID, Name, User Name, Email, Roles, City, Phone, Address, Fax, Creator",
      header: "{id:'ID', name:'Name', user_name:'User Name', email:'Email', roles_mask:'Roles', city:'City', phone:'Phone', address:'Address', fax:'Fax', created_by_id:'Creator'}"
    },
    { title: "Csv Template for Users show", table_name: "users", method_name: "show",
      instruction: "This template is used to export a single User details in CSV format.",
      extra_settings: { include_headers: true, encoding: "UTF-8" }.to_json,
      default_content: "ID, Name, User Name, Email, Roles, City, Phone, Address, Fax, Creator",
      header: "{id:'ID', name:'Name', user_name:'User Name', email:'Email', roles_mask:'Roles', city:'City', phone:'Phone', address:'Address', fax:'Fax', created_by_id:'Creator'}"
    },

    # Account Types
    { title: "Csv Template for AccountTypes index", table_name: "account_types", method_name: "index", header: "{id:'Reg #', code:'Code', title:'Title', comment: 'Comment'}" },
    { title: "Csv Template for AccountTypes show", table_name: "account_types", method_name: "show", header: "{id:'Reg #', code:'Code', title:'Title', comment: 'Comment'}" },

    # Contract Types (DMS / v2 zerobase)
    { title: "Csv Template for ContractTypes index", table_name: "contract_types", method_name: "index", header: "{id:'Reg #', code:'Code', name:'Name', description:'Description', position:'Position'}" },
    { title: "Csv Template for ContractTypes show", table_name: "contract_types", method_name: "show", header: "{id:'Reg #', code:'Code', name:'Name', description:'Description', position:'Position'}" },

    # Contracts (DMS / v2 zerobase)
    { title: "Csv Template for Contracts index", table_name: "contracts", method_name: "index",
      instruction: "This template is used to export contracts list in CSV format.",
      extra_settings: { include_headers: true, encoding: "UTF-8" }.to_json,
      default_content: "ID, Type Code, Type Name, Title, Reference, Status, Effective On, Expires On, Party A Type, Party A ID, Party A Name, Party B Type, Party B ID, Party B Name, Notes, Created At",
      header: "{id:'ID', 'contract_type.code':'Type Code', 'contract_type.name':'Type Name', title:'Title', reference_code:'Reference', status:'Status', effective_on:'Effective On', expires_on:'Expires On', contractable_type:'Party A Type', contractable_id:'Party A ID', 'contractable.name':'Party A Name', party_b_type:'Party B Type', party_b_id:'Party B ID', 'party_b.name':'Party B Name', notes:'Notes', created_at:'Created At'}"
    },
    { title: "Csv Template for Contracts show", table_name: "contracts", method_name: "show",
      instruction: "This template is used to export a single contract in CSV format.",
      extra_settings: { include_headers: true, encoding: "UTF-8" }.to_json,
      default_content: "ID, Type Code, Type Name, Title, Reference, Status, Effective On, Expires On, Party A Type, Party A ID, Party A Name, Party B Type, Party B ID, Party B Name, Notes, Created At",
      header: "{id:'ID', 'contract_type.code':'Type Code', 'contract_type.name':'Type Name', title:'Title', reference_code:'Reference', status:'Status', effective_on:'Effective On', expires_on:'Expires On', contractable_type:'Party A Type', contractable_id:'Party A ID', 'contractable.name':'Party A Name', party_b_type:'Party B Type', party_b_id:'Party B ID', 'party_b.name':'Party B Name', notes:'Notes', created_at:'Created At'}"
    },

    # SysUsers
    { title: "Csv Template for SysUsers index", table_name: "sys_users", method_name: "index",
      instruction: "This template is used to export SysUsers list in CSV format.",
      extra_settings: { include_headers: true, encoding: "UTF-8" }.to_json,
      default_content: "ID, Code, Name, User Group, Status, Occupation, Opening Balance, Balance, Jama/Benam, Mobile, Address",
      header: "{id:'ID', code:'Code', name:'Name', user_group:'User Group', status:'Status', occupation:'Occupation', opening_balance:'Opening Balance', balance:'Balance', jama_benam:'Jama/Benam', mobile:'Mobile', address:'Address'}"
    },
    { title: "Csv Template for SysUsers show", table_name: "sys_users", method_name: "show",
      instruction: "This template is used to export a single SysUser details in CSV format.",
      extra_settings: { include_headers: true, encoding: "UTF-8" }.to_json,
      default_content: "ID, Code, Name, User Group, Status, Occupation, Opening Balance, Balance, Jama/Benam, Mobile, Address",
      header: "{id:'ID', code:'Code', name:'Name', user_group:'User Group', status:'Status', occupation:'Occupation', opening_balance:'Opening Balance', balance:'Balance', jama_benam:'Jama/Benam', mobile:'Mobile', address:'Address'}"
    },
    { title: "Csv Template for SysUsers payables", table_name: "sys_users", method_name: "payable",
      instruction: "This template is used to export a payable SysUser details in CSV format.",
      extra_settings: { include_headers: true, encoding: "UTF-8" }.to_json,
      default_content: "ID, Code, Name, User Group, Status, Occupation, Opening Balance, Balance, Jama/Benam, Mobile, Address",
      header: "{id:'ID', code:'Code', name:'Name', user_group:'User Group', status:'Status', occupation:'Occupation', opening_balance:'Opening Balance', balance:'Balance', jama_benam:'Jama/Benam', mobile:'Mobile', address:'Address'}"
    },
    { title: "Csv Template for SysUsers receiveable", table_name: "sys_users", method_name: "receiveable",
      instruction: "This template is used to export a receiveable SysUser details in CSV format.",
      extra_settings: { include_headers: true, encoding: "UTF-8" }.to_json,
      default_content: "ID, Code, Name, User Group, Status, Occupation, Opening Balance, Balance, Jama/Benam, Mobile, Address",
      header: "{id:'ID', code:'Code', name:'Name', user_group:'User Group', status:'Status', occupation:'Occupation', opening_balance:'Opening Balance', balance:'Balance', jama_benam:'Jama/Benam', mobile:'Mobile', address:'Address'}"
    },

    # User Types
    { title: "Csv Template for UserTypes index", table_name: "user_types", method_name: "index", header: "{id:'Reg #', code:'Code', title:'Title', discount_by_percentage:'Discount %', discount_by_amount:'Discount Amount', comment: 'Comment'}" },
    { title: "Csv Template for UserTypes show", table_name: "user_types", method_name: "show", header: "{id:'Reg #', code:'Code', title:'Title', discount_by_percentage:'Discount %', discount_by_amount:'Discount Amount', comment: 'Comment'}" },

    # User Groups
    { title: "Csv Template for UserGroups index", table_name: "user_groups", method_name: "index", header: "{id:'Reg #', title:'Title', comment: 'Comment'}" },
    { title: "Csv Template for UserGroups show", table_name: "user_groups", method_name: "show", header: "{id:'Reg #', title:'Title', comment: 'Comment'}" },

    # Item Types
    { title: "Csv Template for ItemTypes index", table_name: "item_types", method_name: "index", header: "{id:'Reg #', code:'Code', title:'Title', comment: 'Comment'}" },
    { title: "Csv Template for ItemTypes show", table_name: "item_types", method_name: "show", header: "{id:'Reg #', code:'Code', title:'Title', comment: 'Comment'}" },

    # Products
    { title: "Csv Template for Products index", table_name: "products", method_name: "index", header: "{id:'Reg #', code:'Code', title:'Title', comment: 'Comment'}" },
    { title: "Csv Template for Products show", table_name: "products", method_name: "show", header: "{id:'Reg #', code:'Code', title:'Title', comment: 'Comment'}" },

    # Items
    { title: "Csv Template for Items index", table_name: "items", method_name: "index", header: "{id:'Reg #', code:'Code', title:'Title', comment: 'Comment'}" },
    { title: "Csv Template for Items show", table_name: "items", method_name: "show", header: "{id:'Reg #', code:'Code', title:'Title', comment: 'Comment'}" },

    # Countries
    { title: "Csv Template for Countries index", table_name: "countries", method_name: "index", header: "{id:'Reg #', code:'Code', title:'Title', comment: 'Comment'}" },
    { title: "Csv Template for Countries show", table_name: "countries", method_name: "show", header: "{id:'Reg #', code:'Code', title:'Title', comment: 'Comment'}" },

    # Ledger Books
    { title: "Csv Template for LedgerBooks index", table_name: "ledger_books", method_name: "index",
      header: "{id:'ID', code:'Code', created_at:'Posted Date', 'sys_user.name'=>'User', 'account.title'=>'Account', debit:'Debit', credit:'Credit', balance:'Balance', purchase_sale_detail_id:'PSD #', order_id:'Order #', comment:'Comment'}" },

    # Staff Ledger Books
    { title: "Csv Template for StaffLedgerBooks index", table_name: "staff_ledger_books", method_name: "index",
      header: "{id:'ID', code:'Code', created_at:'Posted Date', 'staff.name'=>'Staff', 'staff.code'=>'Staff Code', 'account.title'=>'Account', debit:'Debit', credit:'Credit', balance:'Balance', salary_detail_id:'SalDet #', salary_id:'Sal #', comment:'Comment'}" },

    # Product Stocks
    { title: "Csv Template for ProductStocks index", table_name: "product_stocks", method_name: "index", header: "{id:'Reg #', code:'Code', title:'Title', comment: 'Comment'}" },
    { title: "Csv Template for ProductStocks show", table_name: "product_stocks", method_name: "show", header: "{id:'Reg #', code:'Code', title:'Title', comment: 'Comment'}" },

    # Stock Transfers: index / show read StockTransfer's list_* methods; detailed
    # is one row per line (StockTransferItem). Also added on deploy by
    # db/migrate/20261127110000_add_stock_transfer_templates.rb where a tenant has none.
    { title: "Csv Template for StockTransfers index", table_name: "stock_transfers", method_name: "index",
      header: "{id:'#', code:'Code', list_date:'Date', from_title:'From', to_title:'To', list_line_count:'Lines', list_products:'Products / items', list_quantity:'Quantity', created_by_name:'Created by', comment:'Comment'}" },
    { title: "Csv Template for StockTransfers show", table_name: "stock_transfers", method_name: "show",
      header: "{id:'#', code:'Code', list_date:'Date', from_title:'From', to_title:'To', list_line_count:'Lines', list_products:'Products / items', list_quantity:'Quantity', created_by_name:'Created by', comment:'Comment'}" },
    { title: "Csv Template for StockTransfers detailed", table_name: "stock_transfers", method_name: "detailed",
      header: "{transfer_number:'Transfer #', transfer_code:'Code', transfer_date:'Date', transfer_from:'From', transfer_to:'To', stockable_kind:'Kind', stockable_title:'Product / item', list_quantity:'Quantity', serials_text:'Serials', comment:'Line comment'}" }
  ]

  # Creation logic — update on re-seed (find_or_create_by only sets attrs on insert)
  csv_templates.each do |template|
    record = CsvTemplate.find_or_initialize_by(
      title: template[:title],
      table_name: template[:table_name],
      method_name: template[:method_name]
    )
    record.header = template[:header] if template[:header]
    record.instruction = template[:instruction] if template[:instruction]
    record.extra_settings = template[:extra_settings] if template[:extra_settings]
    record.default_content = template[:default_content] if template[:default_content]
    was_new = record.new_record?
    record.save!

    puts "#{was_new ? 'Created' : 'Updated'} csv_template: #{record.title}"
  end

end