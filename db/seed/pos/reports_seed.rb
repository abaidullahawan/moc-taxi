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
  #items Type Report
  #---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
  #---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
  #---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------
  reports = [
    # ---------------- Item Types ----------------
    { title: "Default Item Types Report", description: "Default report for Item Types, showing basic details.", report_model: "item_types" },
    { title: "Products Count per Item Type", description: "See how many Products belong to each Item Type.", report_model: "item_types" },
    { title: "Item Type Usage Frequency Over Time", description: "Track how often each Item Type is used (e.g., in sales or transactions) over time.", report_model: "item_types" },
    { title: "Stock Summary by Item Type", description: "View the total stock (or availability) per Item Type.", report_model: "item_types" },
    { title: "Average Price per Item Type", description: "Understand the pricing distribution per Item Type.", report_model: "item_types" },
    { title: "Most and Least Popular Item Types", description: "Based on sales, usage, or creation. Highlight the top 5 and bottom 5 Item Types.", report_model: "item_types" },
    { title: "Inactive Item Types", description: "View Item Types with no associated products.", report_model: "item_types" },
    { title: "Item Type Trends", description: "Track how many new products were added per item type over weeks/months.", report_model: "item_types" },
    { title: "Item Type Value Report", description: "Total monetary value per Item Type (quantity × price).", report_model: "item_types" },
    { title: "Active Item Types", description: "View Item Types with associated products.", report_model: "item_types" },

    # ---------------- Products ----------------
    { title: "Default Products Report", description: "Default report for Products Categories, showing basic details.", report_model: "products" },

    # ---------------- Product Categories ----------------
    { title: "Default Product Categories Report", description: "Default report for Product Categories, showing basic details.", report_model: "product_categories" },
    { title: "Products Count per Product Categories.", description: "See how many Products belong to each Product Categories.", report_model: "product_categories" },
    { title: "Product Categories Usage Frequency Over Time.", description: "Track how often each Product Categories is used (e.g., in sales or transactions) over time.", report_model: "product_categories" },
    { title: "Stock Summary by Product Categories.", description: "View the total stock (or availability) per Product Categories", report_model: "product_categories" },
    { title: "Average Price per Product Categories.", description: "Understand the pricing distribution per Product Categories", report_model: "product_categories" },
    { title: "Most and Least Popular Product Categories.", description: "Based on sales, usage, or creation. Highlight the top 5 and bottom 5 Product Categories", report_model: "product_categories" },
    { title: "Inactive Product Categories", description: "View Product Categories with no associated products.", report_model: "product_categories" },
    { title: "Product Category Trends", description: "Track how many new products were added per Product Category over weeks/months.", report_model: "product_categories" },
    { title: "Product Category Value Report", description: "Total monetary value per Product Category (quantity × price).", report_model: "product_categories" },
    { title: "Active Product Categories", description: "View Product Categories with associated products.", report_model: "product_categories" },

    # ---------------- Product Sub Categories ----------------
    { title: "Default Product Sub Categories Report", description: "Default report for Product Sub Categories, showing basic details.", report_model: "product_sub_categories" },
    { title: "Products Count per Product Sub Categories.", description: "See how many Products belong to each Product Sub Categories.", report_model: "product_sub_categories" },
    { title: "Product Sub Categories Usage Frequency Over Time.", description: "Track how often each Product Sub Categories is used (e.g., in sales or transactions) over time.", report_model: "product_sub_categories" },
    { title: "Stock Summary by Product Sub Categories.", description: "View the total stock (or availability) per Product Sub Categories", report_model: "product_sub_categories" },
    { title: "Average Price per Product Sub Categories.", description: "Understand the pricing distribution per Product Sub Categories", report_model: "product_sub_categories" },
    { title: "Most and Least Popular Product Sub Categories.", description: "Based on sales, usage, or creation. Highlight the top 5 and bottom 5 Product Sub Categories", report_model: "product_sub_categories" },
    { title: "Inactive Product Sub Categories", description: "View Product Sub Categories with no associated products.", report_model: "product_sub_categories" },
    { title: "Product Sub Category Trends", description: "Track how many new products were added per Product Sub Category over weeks/months.", report_model: "product_sub_categories" },
    { title: "Product Sub Category Value Report", description: "Total monetary value per Product Sub Category (quantity × price).", report_model: "product_sub_categories" },
    { title: "Active Product Sub Categories", description: "View Product Sub Categories with associated products.", report_model: "product_sub_categories" },
    
    # ---------------- Items ----------------
    { title: "Default Items Report", description: "Default report for Items, showing basic details.", report_model: "items" },
    { title: "Products Count per Items.", description: "See how many Products belong to each Items.", report_model: "items" },
    { title: "Items Usage Frequency Over Time.", description: "Track how often each Items is used (e.g., in sales or transactions) over time.", report_model: "items" },
    { title: "Stock Summary by Items.", description: "View the total stock (or availability) per Items", report_model: "items" },
    { title: "Average Price per Items.", description: "Understand the pricing distribution per Items", report_model: "items" },
    { title: "Most and Least Popular Items.", description: "Based on sales, usage, or creation. Highlight the top 5 and bottom 5 Items", report_model: "items" },
    { title: "Inactive Items", description: "View Items with no associated products.", report_model: "items" },
    { title: "Item Trends", description: "Track how many new products were added per Item over weeks/months.", report_model: "items" },
    { title: "Item Value Report", description: "Total monetary value per Item (quantity × price).", report_model: "items" },
    { title: "Active Items", description: "View Items with associated products.", report_model: "items" },

    # ---------------- Productions ----------------
    { title: "Default Productions Report", description: "Default report for Productions, showing basic details.", report_model: "productions" },
    { title: "Products Count per Productions.", description: "See how many Products belong to each Productions.", report_model: "productions" },
    { title: "Productions Usage Frequency Over Time.", description: "Track how often each Productions is used (e.g., in sales or transactions) over time.", report_model: "productions" },
    { title: "Stock Summary by Productions.", description: "View the total stock (or availability) per Productions", report_model: "productions" },
    { title: "Average Price per Productions.", description: "Understand the pricing distribution per Productions", report_model: "productions" },
    { title: "Most and Least Popular Productions.", description: "Based on sales, usage, or creation. Highlight the top 5 and bottom 5 Productions", report_model: "productions" },
    { title: "Inactive Productions", description: "View Productions with no associated products.", report_model: "productions" },
    { title: "Production Trends", description: "Track how many new products were added per Production over weeks/months.", report_model: "productions" },
    { title: "Production Value Report", description: "Total monetary value per Production (quantity × price).", report_model: "productions" },
    { title: "Active Productions", description: "View Productions with associated products.", report_model: "productions" },

    # ---------------- Payments ----------------
    { title: "Default Payments Report", description: "Default report for Payments, showing basic details.", report_model: "payments" },
    { title: "Payments — credit only", description: "Payments with credit greater than zero.", report_model: "payments", extra_json: { "variant" => "credit_only" } },
    { title: "Payments — debit only", description: "Payments with debit greater than zero.", report_model: "payments", extra_json: { "variant" => "debit_only" } },
    { title: "Payments — with comments", description: "Payments that have a comment.", report_model: "payments", extra_json: { "variant" => "short_comment" } },

    # ---------------- Stock transfers (Analytics: V2::Concerns::StockTransfers) ----------------
    # Also added on deploy by db/migrate/20261127100000_add_stock_transfer_reports.rb.
    { title: "Stock transfers per route", description: "How many transfers went from each branch to each other branch.", report_model: "stock_transfers" },
    { title: "Stock transfer quantity per product", description: "The quantity of each product or raw item moved between branches (top 20).", report_model: "stock_transfers" },
    { title: "Stock transfers per month", description: "How many transfers were made each month.", report_model: "stock_transfers" },

    # ---------------- Investments ----------------
    { title: "Default Investments Report", description: "Default report for Investments, showing basic details.", report_model: "investments" },

    # ---------------- Loans ----------------
    { title: "Default Loans Report", description: "Default report for Loans, showing basic details.", report_model: "loans" },

    # ---------------- Ledger Books / Staff Ledger Books ----------------
    # The ledger lists keep only these four each (Report::LEDGER_REPORTS);
    # the loop below removes any other ledger_books / staff_ledger_books report.
    *Report.ledger_report_rows,

    # ---------------- System Users ----------------
    { title: "Default System Users Report", description: "Default report for System Users, showing basic details.", report_model: "sys_users" },

    # ---------------- Cities ----------------
    { title: "Default Cities Report", description: "Default report for Cities, showing basic details.", report_model: "cities" },

    # ---------------- Countries ----------------
    { title: "Default Countries Report", description: "Default report for Country, showing basic details.", report_model: "countries" },

    # ---------------- Departments ----------------
    { title: "Default Departments Report", description: "Default report for Department, showing basic details.", report_model: "departments" },

    # ---------------- Accounts ----------------
    { title: "Default Accounts Report", description: "Default report for Department, showing basic details.", report_model: "accounts" },

    # ---------------- Csv Templates ----------------
    { title: "Default Csv Templates Report", description: "Default report for Department, showing basic details.", report_model: "csv_templates" },

    # ---------------- Pdf Templates ----------------
    { title: "Default Pdf Templates Report", description: "Default report for PDF template, showing basic details.", report_model: "pdf_templates" },

    # ---------------- Reports ----------------
    { title: "Default Reports Report", description: "Default report for Reports, showing basic details.", report_model: "reports" },

    # ---------------- Pdf Template Elements ----------------
    { title: "Default Pdf Template Elements Report", description: "Default report for Pdf Template Elements, showing basic details.", report_model: "pdf_template_elements" },

    # ---------------- Users ----------------
    { title: "Default Users Report", description: "Default report for Users, showing basic details.", report_model: "users" },

    # ---------------- Account Types ----------------
    { title: "Default Account Type Report", description: "Default report for Account Type, showing basic details.", report_model: "account_types" },

    # ---------------- Contract Types ----------------
    { title: "Default Contract Types Report", description: "Default report for Contract Types, showing basic details.", report_model: "contract_types" },

    # ---------------- Contracts ----------------
    { title: "Default Contract Report", description: "Default report for Contracts, counts grouped by contract type.", report_model: "contracts" },

    # ---------------- User Types ----------------
    { title: "Default User Types Report", description: "Default report for UserTypes, showing basic details.", report_model: "user_types" },

    # ---------------- User Groups ----------------
    { title: "Default User Groups Report", description: "Default report for User Groups, showing basic details.", report_model: "user_groups" },

    # ---------------- Deal Types ----------------
    { title: "Default Deal Types Report", description: "Default report for Deal Types, showing basic details.", report_model: "deal_types" },

    # ---------------- Task Types ----------------
    { title: "Default Task Types Report", description: "Default report for Task Types, showing basic details.", report_model: "task_types" },

    # ---------------- Lead Projects ----------------
    { title: "Default Lead Projects Report", description: "Default report for Lead Projects, showing basic details.", report_model: "lead_projects" },

    # ---------------- Lead Statuses ----------------
    { title: "Default Lead Statuses Report", description: "Default report for Lead Statuses, showing basic details.", report_model: "lead_statuses" },

    # ---------------- Lead Sources ----------------
    { title: "Default Lead Sources Report", description: "Default report for Lead Sources, showing basic details.", report_model: "lead_sources" },

    # ---------------- Client Statuses ----------------
    { title: "Default Client Statuses Report", description: "Default report for Client Statuses, showing basic details.", report_model: "client_statuses" },

    # ---------------- Leads ----------------
    { title: "Default Leads Report", description: "Default report for Leads, showing basic details.", report_model: "leads" },

    # ---------------- Product Stocks ----------------
    { title: "Default Product Stock Report", description: "Default report for Product Stock, showing basic details.", report_model: "product_stocks" },

    # ---------------- Staff Stocks ----------------
    { title: "Default Staffs Report", description: "Default Staffs Report", report_model: "staffs" },

    # ---------------- Expense Types ----------------
    { title: "Default Expense Types Report", description: "Default Expense Types Report", report_model: "expense_types" },
    
    # ---------------- Expense Vouchers ----------------
    { title: "Default Expense Vouchers Report", description: "Default Expense Vouchers Report", report_model: "expense_vouchers" },
    
    # ---------------- Expenses ----------------
    { title: "Default Expenses Report", description: "Default Expenses Report", report_model: "expenses" },

    # ---------------- Follow Ups ----------------
    { title: "Default Follow Ups Report", description: "Default Follow Ups Report", report_model: "follow_ups" },

    # ---------------- Call Logs ----------------
    { title: "Default Call Logs Report", description: "Default report for Call Logs, showing basic details (caller, phone, type, duration, called_at).", report_model: "call_logs" },
    { title: "Incoming Calls Report", description: "All incoming calls within the current filters.", report_model: "call_logs", extra_json: { "variant" => "by_type", "call_type" => "incoming" } },
    { title: "Outgoing Calls Report", description: "All outgoing calls within the current filters.", report_model: "call_logs", extra_json: { "variant" => "by_type", "call_type" => "outgoing" } },
    { title: "Missed Calls Report", description: "All missed calls within the current filters. Useful for follow-ups.", report_model: "call_logs", extra_json: { "variant" => "by_type", "call_type" => "missed" } },
    { title: "Today Call Logs", description: "All calls logged today across users.", report_model: "call_logs", extra_json: { "variant" => "today", "date_field" => "called_at" } },
    { title: "Call Volume Trends", description: "Number of calls per day/week/month over time. Useful to spot peak hours and busy days.", report_model: "call_logs", extra_json: { "variant" => "trends", "group_by" => "called_at" } },
    { title: "Calls by Type Summary", description: "Aggregated count of calls grouped by call_type (incoming / outgoing / missed).", report_model: "call_logs", extra_json: { "variant" => "summary", "group_by" => "call_type" } },
    { title: "Calls per Staff", description: "Number of calls logged grouped by the staff/user who recorded them.", report_model: "call_logs", extra_json: { "variant" => "summary", "group_by" => "user_id" } },
    { title: "Calls per CRM Contact", description: "Number of calls grouped by linked CRM contact (sys_user). Highlights most contacted leads/clients.", report_model: "call_logs", extra_json: { "variant" => "summary", "group_by" => "sys_user_id" } },
    { title: "Most Contacted Numbers", description: "Top phone numbers by call frequency. Useful for identifying VIP/repeat callers.", report_model: "call_logs", extra_json: { "variant" => "top_n", "group_by" => "phone_number", "limit" => 20 } },
    { title: "Average Call Duration by Type", description: "Average call duration (seconds) broken down by call_type.", report_model: "call_logs", extra_json: { "variant" => "average", "metric" => "duration", "group_by" => "call_type" } },
    { title: "Long Calls Over Five Minutes", description: "All calls longer than 300 seconds. Useful to review high-engagement conversations.", report_model: "call_logs", extra_json: { "variant" => "filter", "duration_gt" => 300 } },
    { title: "Short Calls Under Thirty Seconds", description: "Calls shorter than 30 seconds - often dropped or unsuccessful contact attempts.", report_model: "call_logs", extra_json: { "variant" => "filter", "duration_lt" => 30 } },
    { title: "Calls Without Notes", description: "Calls that were logged but have no notes attached. Useful for compliance / follow-up.", report_model: "call_logs", extra_json: { "variant" => "filter", "notes_blank" => true } },
    { title: "Active Callers Last Thirty Days", description: "Phone numbers / contacts that have called or been called in the last 30 days.", report_model: "call_logs", extra_json: { "variant" => "active", "window_days" => 30 } },
    { title: "Inactive Contacts Last Ninety Days", description: "CRM contacts that have not had a call logged in the last 90 days. Useful for re-engagement.", report_model: "call_logs", extra_json: { "variant" => "inactive", "window_days" => 90 } },

    # ---------------- Inward without Racking (gate entries) ----------------
    # Each variant below maps to a scope in V2::Zerobase::OrderInwardsController
    # #apply_report_variant. Only add a report here once its variant exists,
    # otherwise the export silently returns the unfiltered list.
    { title: "Default Inward without Racking Report", description: "All gate entries matching the current filters, with party, lots and declared quantity.", report_model: "order_inwards" },
    { title: "Gate Entries Awaiting Racking", description: "Arrivals whose declared quantity has not yet been fully placed into a room and rack.", report_model: "order_inwards", extra_json: { "variant" => "awaiting_racking" } },
    { title: "Gate Entries Fully Racked", description: "Arrivals whose every lot has been placed into storage.", report_model: "order_inwards", extra_json: { "variant" => "fully_racked" } },

    # ---------------- Outward without Racking (gate passes) ----------------
    { title: "Default Outward without Racking Report", description: "All gate passes matching the current filters, with party, lots and released quantity.", report_model: "order_outwards" },
    { title: "Gate Passes Pending Issue", description: "Departures with no storage issue raised against them yet.", report_model: "order_outwards", extra_json: { "variant" => "pending_issue" } },
    { title: "Gate Passes Issued From Racking", description: "Departures already matched to a storage issue.", report_model: "order_outwards", extra_json: { "variant" => "issued" } },

    # ---------------- Inward with Racking (storage receipts) ----------------
    { title: "Default Inward with Racking Report", description: "All storage receipts matching the current filters, with marka, challan, room, rack and stock.", report_model: "cold_storage_inwards" },
    { title: "Receipts Still Holding Stock", description: "Receipts with stock remaining in the rooms.", report_model: "cold_storage_inwards", extra_json: { "variant" => "still_held" } },
    { title: "Cleared Receipts", description: "Receipts whose stock has been fully issued back to the party.", report_model: "cold_storage_inwards", extra_json: { "variant" => "cleared" } },
    { title: "Long Held Stock", description: "Receipts still holding stock, oldest first. The lots to chase for collection.", report_model: "cold_storage_inwards", extra_json: { "variant" => "aging" } },
    { title: "Receipts With Loading Wages", description: "Receipts with carriage and loading booked against a staff member.", report_model: "cold_storage_inwards", extra_json: { "variant" => "wages" } },

    # ---------------- Outward with Racking (storage issues) ----------------
    { title: "Default Outward with Racking Report", description: "All storage issues matching the current filters, with marka, challan, room, rack, stock and rent.", report_model: "cold_storage_outwards" },
    { title: "Issues With Rent Billed", description: "Storage issues that carry a priced rent bill.", report_model: "cold_storage_outwards", extra_json: { "variant" => "rent_billed" } },
    { title: "Issues Without Rent Billed", description: "Storage issues where rent was never priced - usually a missing closed date or rate.", report_model: "cold_storage_outwards", extra_json: { "variant" => "filter", "total_pandri_bill_blank" => true } },
    { title: "Long Storage Issues", description: "Issues billed for more than six storage periods - goods held a long time.", report_model: "cold_storage_outwards", extra_json: { "variant" => "filter", "panelty_pandri_gt" => 6 } },

    # ---------------- Pools (Team Member Pools) ----------------
    # NOTE: each title normalizes (downcase + spaces -> "_") to a method in V2::Concerns::Pools.
    { title: "Default Pools Report", description: "Default report for Team Member Pools, counts grouped by project.", report_model: "pools" },
    { title: "Members Count Per Pool", description: "Number of team members in each pool.", report_model: "pools" },
    { title: "Pools Per Project", description: "Number of pools grouped by project.", report_model: "pools" },

    # ---------------- Sales (voucher headers) ----------------
    { title: "Default Sales Report", description: "Default report for Sales, showing basic voucher details (company, customer, total bill, paid, remaining).", report_model: "sales" },
    { title: "Today Sales", description: "All sales created today.", report_model: "sales", extra_json: { "variant" => "today", "date_field" => "created_at" } },
    { title: "Sales by Company", description: "Sales grouped by company (sys_user). Highlights top customers by billing.", report_model: "sales", extra_json: { "variant" => "summary", "group_by" => "sys_user_id" } },
    { title: "Sales by Account", description: "Sales grouped by the account the payment was booked against.", report_model: "sales", extra_json: { "variant" => "summary", "group_by" => "account_id" } },
    { title: "Sales by Kind", description: "Aggregated totals grouped by voucher kind (Sale / SaleReturn / OutWard ...).", report_model: "sales", extra_json: { "variant" => "summary", "group_by" => "kind" } },
    { title: "Sales Volume Trends", description: "Total billed per day/week/month over time. Useful to spot peak periods.", report_model: "sales", extra_json: { "variant" => "trends", "group_by" => "created_at", "metric" => "total_bill" } },
    { title: "Pending Sales Payments", description: "Sales where the remaining balance (total - discount - paid) is greater than zero.", report_model: "sales", extra_json: { "variant" => "filter", "remaining_gt" => 0 } },
    { title: "Fully Paid Sales", description: "Sales that are fully settled (no remaining balance).", report_model: "sales", extra_json: { "variant" => "filter", "remaining_eq" => 0 } },
    { title: "Overpaid Sales", description: "Sales where payments exceed the billed amount (customer in credit).", report_model: "sales", extra_json: { "variant" => "filter", "remaining_lt" => 0 } },
    { title: "Sales Discount Summary", description: "Total discount given, grouped by company. Useful to review discount policy.", report_model: "sales", extra_json: { "variant" => "summary", "metric" => "discount_price", "group_by" => "sys_user_id" } },
    { title: "Top Customers by Billing", description: "Top companies/customers ranked by total billed amount.", report_model: "sales", extra_json: { "variant" => "top_n", "group_by" => "sys_user_id", "metric" => "total_bill", "limit" => 20 } },
    { title: "Trips per Sale", description: "Number of route/trip line items per sale. Highlights multi-leg bookings.", report_model: "sales", extra_json: { "variant" => "summary", "group_by" => "id", "metric" => "line_items_count" } },

    # ---------------- Purchases (voucher headers) ----------------
    { title: "Default Purchases Report", description: "Default report for Purchases, showing basic voucher details (supplier, total bill, paid, remaining).", report_model: "purchases" },
    { title: "Today Purchases", description: "All purchases created today.", report_model: "purchases", extra_json: { "variant" => "today", "date_field" => "created_at" } },
    { title: "Purchases by Supplier", description: "Purchases grouped by supplier (sys_user). Highlights top suppliers by spend.", report_model: "purchases", extra_json: { "variant" => "summary", "group_by" => "sys_user_id" } },
    { title: "Purchases by Account", description: "Purchases grouped by the account the payment was booked against.", report_model: "purchases", extra_json: { "variant" => "summary", "group_by" => "account_id" } },
    { title: "Purchases by Kind", description: "Aggregated totals grouped by voucher kind (Purchase / PurchaseReturn / InWard ...).", report_model: "purchases", extra_json: { "variant" => "summary", "group_by" => "kind" } },
    { title: "Purchase Volume Trends", description: "Total purchased per day/week/month over time. Useful to spot procurement peaks.", report_model: "purchases", extra_json: { "variant" => "trends", "group_by" => "created_at", "metric" => "total_bill" } },
    { title: "Pending Purchase Payments", description: "Purchases where the remaining balance (total - discount - paid) is greater than zero (payable to supplier).", report_model: "purchases", extra_json: { "variant" => "filter", "remaining_gt" => 0 } },
    { title: "Fully Paid Purchases", description: "Purchases that are fully settled (no remaining balance).", report_model: "purchases", extra_json: { "variant" => "filter", "remaining_eq" => 0 } },
    { title: "Overpaid Purchases", description: "Purchases where payments exceed the billed amount (supplier in credit).", report_model: "purchases", extra_json: { "variant" => "filter", "remaining_lt" => 0 } },
    { title: "Purchases Discount Summary", description: "Total discount received, grouped by supplier.", report_model: "purchases", extra_json: { "variant" => "summary", "metric" => "discount_price", "group_by" => "sys_user_id" } },
    { title: "Top Suppliers by Spend", description: "Top suppliers ranked by total billed amount.", report_model: "purchases", extra_json: { "variant" => "top_n", "group_by" => "sys_user_id", "metric" => "total_bill", "limit" => 20 } },
    { title: "Items per Purchase", description: "Number of line items per purchase voucher.", report_model: "purchases", extra_json: { "variant" => "summary", "group_by" => "id", "metric" => "line_items_count" } },

    # ---------------- Sales invoices and returns (voucher lists) ----------------
    { title: "Default Sales Invoices Report", description: "Default report for Sales Invoices: the invoices matching the list's filters.", report_model: "sales_invoices" },
    { title: "Default Sale Returns Report", description: "Default report for Sale Returns: the returns matching the list's filters.", report_model: "sale_returns" },
    { title: "Default Purchase Returns Report", description: "Default report for Purchase Returns: the returns matching the list's filters.", report_model: "purchase_returns" }
  ]

  # ✅ One single loop to seed them all
  # reports.each do |attrs|
  #   Report.find_or_create_by!(title: attrs[:title], report_model: attrs[:report_model]) do |report|
  #     report.description = attrs[:description]
  #     report.link = nil
  #     report.extra_json = {}
  #   end
  # end
  reports.each do |attrs|
    # Title is globally unique (validates_uniqueness_of :title), so match on title
    # alone — otherwise a report whose report_model changed across seed versions
    # would be rebuilt and collide on the unique title.
    report = Report.find_or_initialize_by(title: attrs[:title])

    action = report.new_record? ? 'Created' : 'Updated'

    report.report_model = attrs[:report_model]
    report.description = attrs[:description]
    report.link = attrs.key?(:link) ? attrs[:link] : nil
    report.extra_json = attrs.fetch(:extra_json, {})
    report.code = attrs[:code] if attrs[:code].present?

    report.save!
  
    puts "#{action} report: #{report.title}"
  end

  # Earlier seeds added eight "Ledger book — ... (oldest/newest first)" rows to
  # each ledger list; only the four seeded above stay (soft delete).
  Report::LEDGER_REPORTS.each do |model, list|
    kept = list.map { |attrs| attrs[:title] }
    Report.where(report_model: model).where.not(title: kept).each do |report|
      report.destroy
      puts "Removed report: #{report.title}"
    end
  end

end









