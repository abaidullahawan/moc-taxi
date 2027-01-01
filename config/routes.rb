Rails.application.routes.draw do
  # Flat routes, as moc-pos has them: the plain /<slug> serves the v2 page, so
  # /products opens the converted products list instead of the old v1 one.
  #
  # Declared before the v1 `resources` blocks below: Rails takes the first
  # matching route, so these own exactly the verbs listed here and everything
  # else on the same path (v1 create/update/destroy, collection actions) falls
  # through to v1.
  #
  # Names are the v2 ones with `v2_<type>_` replaced by `flattened_`, which is
  # how V2Route#v2_route finds them, so every view that builds its links with
  # v2_route gets the plain address. Keep that shape when adding one.
  #
  # Unlike moc-pos, the /v2/<type>/... routes stay declared (base views still
  # call the send("v2_#{type}_..._path") helpers directly); the GET pages among
  # them 301 here instead, see the block above `namespace :v2`.
  #
  # Split voucher lists and taxi orders use plain URLs on this install (moc-taxi);
  # v2_route and the redirects below keep /v2/taxi/... bookmarks working. Create
  # / update / member actions stay on their /v2 or /taxi paths.

  # Purchase list. v2_route("v2_<type>_purchases_path") resolves to this helper.
  # Create stays on /v2/<type>/purchases (the form passes via: :post).
  get '/purchases', to: 'v2/taxi/purchases#index', as: :flattened_purchases

  # Taxi legacy sale/purchase book index (no /taxi prefix).
  # GET for search/bookmarks; POST so PDF/CSV export carries filters in the body
  # (long Ransack query strings were overflowing the 4KB session cookie via referrer).
  get '/purchase_sale_details',
      to: 'taxi/purchase_sale_details#index',
      as: :flattened_purchase_sale_details
  # PDF export: stash filters in cache, then open a short GET (session cookie stays small).
  post '/purchase_sale_details/export_stash',
       to: 'taxi/purchase_sale_details#stash_index_export',
       as: :flattened_purchase_sale_details_export_stash

  get '/purchase_sale_details/new',
      to: 'taxi/purchase_sale_details#new',
      as: :new_flattened_purchase_sale_detail

  # Ride-level sale book (one row per purchase_sale_item / route).
  get '/purchase_sale_items',
      to: 'taxi/purchase_sale_items#index',
      as: :flattened_purchase_sale_items

  # Bookmarks to /sales_invoices land on the flat sale book.
  flattened_sales_invoices_redirect = lambda do |_params, req|
    qs = Rack::Utils.parse_query(req.query_string)
    qs['sale'] = 'true'
    target = '/purchase_sale_details'
    rest = qs.to_query
    rest.present? ? "#{target}?#{rest}" : "#{target}?sale=true"
  end
  get '/sales_invoices', to: redirect(flattened_sales_invoices_redirect), as: :flattened_sales_invoices

  new_flattened_sales_invoice_redirect = lambda do |_params, req|
    qs = Rack::Utils.parse_query(req.query_string)
    qs['transaction_type'] = 'sale'
    qs['product'] = 'true' unless qs.key?('product')
    target = '/purchase_sale_details/new'
    rest = qs.to_query
    rest.present? ? "#{target}?#{rest}" : "#{target}?transaction_type=sale&product=true"
  end
  get '/sales_invoices/new', to: redirect(new_flattened_sales_invoice_redirect), as: :new_flattened_sales_invoice

  %w[sale_returns sale_settlements purchase_returns purchase_settlements].each do |slug|
    get "/#{slug}", to: "v2/taxi/#{slug}#index", as: :"flattened_#{slug}"
  end

  get '/sale_orders', to: 'taxi/sale_orders#index', as: :flattened_sale_orders
  get '/purchase_orders', to: 'taxi/purchase_orders#index', as: :flattened_purchase_orders

  # GET /<slug> -> v2/zerobase/<slug>#index
  flat_zerobase_slugs = %w[
    products items accounts cities countries departments expenses
    expense_types expense_vouchers follow_ups item_types ledger_books payments
    pdf_templates pdf_template_elements product_categories product_stocks
    product_sub_categories reports staffs staff_ledger_books sys_users users
    user_groups user_types profit_reports
    client_statuses contract_summaries csv_templates deal_types keepr_accounts
    keepr_journals lead_projects lead_sources lead_statuses leads
    account_types call_logs complaints contract_types contracts pools task_types
    notes analytics records product_summaries accounts_summaries
    staff_summaries user_summaries expense_voucher_summaries
    sales expense_summaries purchase_summaries team_members logs
    product_stock_logs remarks maintenances
  ]
  flat_zerobase_slugs.each do |slug|
    get "/#{slug}", to: "v2/zerobase/#{slug}#index", as: :"flattened_#{slug}"
  end

  # Collection actions. Declared before the /<slug>/:id member routes below so
  # "transfer" etc. are not swallowed as an :id.
  flat_collection_actions = {
    'payments' => %w[transfer],
    'keepr_accounts' => %w[balance_sheet_keepr cash_flow_keepr profit_and_loss_keepr trial_balance_keepr],
    'leads' => %w[unassigned_leads lead_killer board board_cards next_code check_duplicate],
    'ledger_books' => %w[only_credit only_debit trial_balance transfer account_payment download_file],
    'staff_ledger_books' => %w[only_credit only_debit trial_balance transfer account_payment download_file]
  }
  flat_collection_actions.each do |slug, actions|
    actions.each do |action|
      get "/#{slug}/#{action}", to: "v2/zerobase/#{slug}##{action}", as: :"#{action}_flattened_#{slug}"
    end
  end

  # GET /expenses/new, /expense_vouchers/new, and /payments/new -> the v2 forms.
  # POST to the plain paths stays v1 (or falls through), so those forms keep
  # posting to their /v2 create.
  get '/expenses/new', to: 'v2/zerobase/expenses#new', as: :new_flattened_expense
  get '/expense_vouchers/new', to: 'v2/zerobase/expense_vouchers#new', as: :new_flattened_expense_voucher
  get '/payments/new', to: 'v2/zerobase/payments#new', as: :new_flattened_payment

  # sys_users member pages -> v2. A v1 `resources :sys_users` still exists, so
  # :id is limited to digits: its collection actions (/sys_users/payable,
  # /sys_users/sys_user_balance, which billing and the cold-storage forms
  # fetch ...) must fall through to v1.
  scope constraints: { id: /\d+/ } do
    c = 'v2/zerobase/sys_users'
    get    '/sys_users/new',      to: "#{c}#new",     as: :new_flattened_sys_user
    post   '/sys_users',          to: "#{c}#create",  as: nil
    get    '/sys_users/:id/edit', to: "#{c}#edit",    as: :edit_flattened_sys_user
    get    '/sys_users/:id',      to: "#{c}#show",    as: :flattened_sys_user
    patch  '/sys_users/:id',      to: "#{c}#update",  as: nil
    put    '/sys_users/:id',      to: "#{c}#update",  as: nil
    delete '/sys_users/:id',      to: "#{c}#destroy", as: nil
  end

  # Full member routes for the v2-only modules. :id is digits only (moc-pos
  # leaves it open), so a v1 collection action on the same path, such as
  # /cities/download_file, still reaches v1 instead of being read as an :id.
  flat_member_slugs = %w[
    cities client_statuses csv_templates deal_types keepr_accounts
    keepr_journals lead_projects lead_sources lead_statuses leads
    account_types call_logs complaints contract_types contracts pools
    task_types analytics records remarks maintenances profit_reports
    expense_types products product_stocks staffs ledger_books staff_ledger_books
    departments
  ]
  scope constraints: { id: /\d+/ } do
    flat_member_slugs.each do |slug|
      c = "v2/zerobase/#{slug}"
      one = slug.singularize
      get    "/#{slug}/new",      to: "#{c}#new",     as: :"new_flattened_#{one}"
      post   "/#{slug}",          to: "#{c}#create",  as: nil
      get    "/#{slug}/:id/edit", to: "#{c}#edit",    as: :"edit_flattened_#{one}"
      get    "/#{slug}/:id",      to: "#{c}#show",    as: :"flattened_#{one}"
      patch  "/#{slug}/:id",      to: "#{c}#update",  as: nil
      put    "/#{slug}/:id",      to: "#{c}#update",  as: nil
      delete "/#{slug}/:id",      to: "#{c}#destroy", as: nil
    end
  end

  # Background PDF exports (PdfExportJob): the page polls status, then fetches
  # the file. See ExportsController.
  get '/exports',                 to: 'exports#index',    as: :exports_list
  get '/exports/:token',          to: 'exports#status',   as: :export_status
  # The optional trailing file name is cosmetic: a PDF opened in the browser
  # is printed / saved under the last URL segment when it carries no title.
  get '/exports/:token/download(/:filename)', to: 'exports#download', as: :export_download,
                                              format: false, constraints: { filename: %r{[^/]+} }
  get '/exports/:token/preview',  to: 'exports#preview',  as: :export_preview

  resources :product_groups
  resources :plot_divisions
  resources :maintenances
  resources :parking_sites
  resources :remarks
  require 'sidekiq/web'
  mount Sidekiq::Web => '/sidekiq'
  # Database browser (rails_db gem), developer role only. See
  # config/initializers/rails_db.rb.
  authenticate :user, ->(user) { user.developer? } do
    mount_rails_db_routes
  end
  # A voice note's recording, for the CRM's players (NoteAudiosController).
  get 'note_audios/:id', to: 'note_audios#show', as: :note_audio, constraints: { id: /\d+/ }, format: false
  namespace :api do
    post 'sale_data_api/new', to: 'sale_data_api#new'
    post 'crm_data_api/create', to: 'crm_data_api#create'
    post 'crm_data_api/new', to: 'crm_data_api#new'
    post 'auth/login', to: 'auth#login'
    post 'call-logs', to: 'call_logs_api#create'
    get 'leads', to: 'leads_api#index'
    get 'leads/options', to: 'leads_api#options'
    get 'leads/counts', to: 'leads_api#counts'
    patch 'leads/:id/agent', to: 'leads_api#transfer', constraints: { id: /\d+/ }
    post 'leads', to: 'leads_api#create'
    get 'leads/:id', to: 'leads_api#show', constraints: { id: /\d+/ }
    patch 'leads/:id', to: 'leads_api#update', constraints: { id: /\d+/ }
    put 'leads/:id', to: 'leads_api#update', constraints: { id: /\d+/ }
    delete 'leads/:id', to: 'leads_api#destroy', constraints: { id: /\d+/ }
    get 'leads/:lead_id/notes', to: 'lead_notes_api#index', constraints: { lead_id: /\d+/ }
    post 'leads/:lead_id/notes', to: 'lead_notes_api#create', constraints: { lead_id: /\d+/ }
    get 'leads/:lead_id/notes/:id/audio', to: 'lead_notes_api#audio', constraints: { lead_id: /\d+/, id: /\d+/ }
    delete 'leads/:lead_id/notes/:id', to: 'lead_notes_api#destroy', constraints: { lead_id: /\d+/, id: /\d+/ }
    get 'follow-ups', to: 'follow_ups_api#index'
    get 'follow-ups/options', to: 'follow_ups_api#options'
    post 'follow-ups', to: 'follow_ups_api#create'
    get 'follow-ups/:id', to: 'follow_ups_api#show', constraints: { id: /\d+/ }
    patch 'follow-ups/:id', to: 'follow_ups_api#update', constraints: { id: /\d+/ }
    put 'follow-ups/:id', to: 'follow_ups_api#update', constraints: { id: /\d+/ }
    delete 'follow-ups/:id', to: 'follow_ups_api#destroy', constraints: { id: /\d+/ }
    # Two-way sync with the AAZ Group app: the paths its API request names,
    # beside the ones above.
    get 'notes', to: 'lead_notes_api#feed'
    get 'follow_ups', to: 'follow_ups_api#index'
    post 'leads/:lead_id/follow_ups', to: 'follow_ups_api#create', constraints: { lead_id: /\d+/ }
    patch 'follow_ups/:id', to: 'follow_ups_api#update', constraints: { id: /\d+/ }
    get 'activity', to: 'activity_api#index'
    get 'whatsapp/messages', to: 'whatsapp_api#messages'
    post 'leads/:lead_id/whatsapp', to: 'whatsapp_api#create', constraints: { lead_id: /\d+/ }
    post 'leads/:lead_id/call_logs', to: 'call_logs_api#create_for_lead', constraints: { lead_id: /\d+/ }
    get 'users', to: 'users_api#index'
    get 'users/options', to: 'users_api#options'
    post 'users', to: 'users_api#create'
  end
  resources :compaigns do
    collection do
      resources :analytics
    end
  end
  resources :compaign_entries

  resources :plot_mappings

  resources :map_images do
    collection do
      get :map_images_request, to: 'markers#map_images_request'
    end
  end

  resources :markers do
    collection do
      get :markers_request, to: 'markers#markers_request'
    end
  end

  get 'sms/index'
  get 'sms/sms_to_staff'
  resources :staff_deals do
    collection do
      get :view_history, to: 'staff_deals#view_history'
    end
  end
    
  resources :map_columns
  get :generate_csv, to: 'map_columns#generate_csv'
  resources :property_plans do
    collection do
      get :property_installment, to: 'property_plans#property_installment'
      get :property_installment_bulk, to: 'property_plans#property_installment_bulk'
      put :property_installment_update, to: 'property_plans#update_installment'
      patch :property_installment_update, to: 'property_plans#update_installment'
    end
    member do
      get :property_installment_edit, to: 'property_plans#edit_property_installment'
      get :challan_form, to: 'property_plans#challan_form'
    end
  end
  resources :product_warranties do
    get :serials, on: :collection
  end
  # One row per serial, each side its own page (WarrantySerialsController);
  # new/edit enter a voucher's serials for one product (a product_warranties row).
  # serials: the Serial filter's search (?term=), for its multi-select.
  resources :purchase_warranties, except: :show do
    get :serials, on: :collection
  end
  resources :sale_warranties, except: :show do
    get :serials, on: :collection
  end
  # Serial stock-take: a product's serials in stock made the units on its shelf
  # (SerialAdjustmentsController); zero_stock does every product with stock 0.
  resources :serial_adjustments, only: %i[index new create show destroy] do
    post :zero_stock, on: :collection
  end
  # Branches: where stock is held and documents are made, and who may use each.
  # switch is the navbar's branch pick.
  resources :branches do
    patch :restore, on: :member
    patch :switch, on: :collection
  end
  # How far back each role / user may see sales and purchases (HistoryLimits),
  # set by the company's super admin.
  resource :history_limits, only: %i[edit update]
  get '/history_limits', to: redirect('/history_limits/edit')
  # Stock moved between branches.
  resources :stock_transfers do
    patch :restore, on: :member
    collection do
      post :serial_check
      post :bulk_destroy
      post :bulk_restore
      post :bulk_really_destroy
    end
  end
  resources :serial_numbers
  resources :warranties
  resources :cold_storage_inwards do
    collection do
      get :stock_report_in_out, to: 'cold_storage_inwards#stock_report_in_out'
      get :seasonal_stock_report, to: 'cold_storage_inwards#seasonal_stock_report'
      get :bill_report_for_arti, to: 'cold_storage_inwards#bill_report_for_arti'
      get :detail_bill_report_for_arti, to: 'cold_storage_inwards#detail_bill_report_for_arti'
      get :list_for_arti_bill, to: 'cold_storage_inwards#list_for_arti_bill'
      get :stock_report_by_arti, to: 'cold_storage_inwards#stock_report_by_arti'      
      get :list_for_arti_bill_report, to: 'cold_storage_inwards#list_for_arti_bill_report'
    end
  end
  resources :cold_storage_outwards do
    collection do
      get :get_outward_storage_stock_data, to: 'cold_storage_outwards#get_outward_storage_stock_data'
    end
  end
  resources :order_inwards do
    collection do
      get :get_order_inward_product_data, to: 'order_inwards#get_order_inward_product_data'
      get :get_order_inward_supplier_data, to: 'order_inwards#get_order_inward_supplier_data'
      get :check_duplicate_challan, to: 'order_inwards#check_duplicate_challan'
    end
  end
  
  resources :order_outwards do
    collection do
      get :get_outward_party_data, to: 'order_outwards#get_outward_party_data'
      get :get_outward_marka_data, to: 'order_outwards#get_outward_marka_data'
      get :get_outward_challan_data, to: 'order_outwards#get_outward_challan_data'
      get :get_outward_stock_data, to: 'order_outwards#get_outward_stock_data'
    end
  end

  resources :projects
  resources :project_investments do
    collection do
      get :project_users
    end 
  end
  resources :project_expenses 
  resources :product_stocks do
    collection do
      get :view_history, to: 'product_stocks#view_history'
    end
  end
  resources :gates
  resources :staff_ledger_books do
    member do
      post :create_payment
    end
    collection do
      get :transfer, to: 'staff_ledger_books#transfer'
      get :view_history, to: 'staff_ledger_books#view_history'
      get :analytics
      get :salary_sheet
    end
  end
  resources :product_stock_exchanges
  resources :helps
  resources :order_items
  resources :chart_of_account_links, only: [:index, :edit, :update, :destroy] do
    collection do
      post 'add_chart_of_account_link'
    end
  end
  resources :chart_of_accounts do
    member do
      get :get_children
      get :coa_trail_balance
    end
  end
  resources :orders do
    collection do
      get :biller, to: 'orders#biller'
      get :auto_print, to: 'orders#auto_print'
      get :print_bulk, to: 'orders#print_bulk'
      get :view_history, to: 'orders#view_history'
      get :dynamic_pdf, to: 'orders#dynamic_pdf'
      get :booking_reciept, to: 'orders#booking_reciept'
      get :booking_confirm_receipt, to: 'orders#booking_confirm_receipt'
      get :booking_form_print, to: 'orders#booking_form_print'
      get :apartment_booking_form_pdf, to: 'orders#apartment_booking_form_pdf'
    end
    member do
      get :transfer, to: 'orders#transfer'
      get :split_order, to: 'orders#split_order'
      get :delete_unpaid_installments, to: 'orders#delete_unpaid_installments'
      get :booking_print, to: 'orders#booking_print'
      get :booking_cancel, to: 'orders#booking_cancel'
      get :booking_pending, to: 'orders#booking_pending'
      get :allotment_letter, to: 'orders#allotment_letter'
    end
  end
  resources :production_cycles do
    collection do
      get :jalai, to: 'production_cycles#index_jalai'
      get :nakasi, to: 'production_cycles#index_nakasi'
      get :new_nakasi, to: 'production_cycles#new_nakasi'
      get :new_jalai, to: 'production_cycles#new_jalai'
    end
    member do
      get :edit_jalai, to: 'production_cycles#edit_jalai'
      get :edit_nakasi, to: 'production_cycles#edit_nakasi'
      get :show_jalai, to: 'production_cycles#show_jalai'
      get :show_nakasi, to: 'production_cycles#show_nakasi'
    end
  end
  resources :production_blocks
  resources :production_block_types do
    collection do
      get :analytics
      get :view_history, to: 'production_block_types#view_history'
    end
  end
  resources :daily_books do
    collection do
      get :khakar, to: 'daily_books#index_khakar'
      get :nakasi, to: 'daily_books#index_nakasi'
      get :new_khakar, to: 'daily_books#new_khakar'
      get :stock_new_khakar, to: 'daily_books#stock_new_khakar'
      get :new_nakasi, to: 'daily_books#new_nakasi'
      get :production_report, to: 'daily_books#production_report'
      get :total_production_report, to: 'daily_books#total_production_report'
    end
    member do
      get :edit_khakar, to: 'daily_books#edit_khakar'
      get :show_khakar, to: 'daily_books#show_khakar'
      get :show_khakar, to: 'daily_books#show_nakasi'
      get :edit_pather_khakar_waste, to: 'daily_books#edit_pather_khakar_waste'
      get :stock_edit_khakar, to: 'daily_books#stock_edit_khakar'
      get :edit_nakasi, to: 'daily_books#edit_nakasi'
    end
  end

  resources :staff_raw_products
  resources :raw_products
  resources :departments
  resources :expense_entries do
    collection do
      get :view_history, to: 'expense_entries#view_history'
      get :analytics
      # Each tab of the index is its own address, so a tab can be bookmarked and
      # reloaded into. They all render #index and set params[:tab] for it.
      get :breakdown,     to: 'expense_entries#index', defaults: { tab: 'breakdown' }
      get :trial_balance, to: 'expense_entries#index', defaults: { tab: 'ledger_tb' }
      get :logs,          to: 'expense_entries#index', defaults: { tab: 'logs' }
      get :import_export, to: 'expense_entries#index', defaults: { tab: 'import' }
    end
  end
  resources :salary_details do
    collection do
      get :vehicle, to: 'salary_details#index_vehicle'
      get :khakar, to: 'salary_details#index_khakar'
      get :nakasi, to: 'salary_details#index_nakasi'
      get :pather, to: 'salary_details#index_batha'
      get :khakar_full, to: 'salary_details#index_khakar_full'
      get :advance_all
      get :analytics
      get :view_history, to: 'salary_details#view_history'
    end
  end
  get :salary_detail_edit_salaries, to: 'salary_details#edit_bulk', as: :salary_detail_edit_bulk
  get :confirm_index, to: 'payments#confirm_index', as: :confirm_index
  post :confirmable_change, to: 'payments#confirmable_change', as: :confirmable_change
  post :confirmable_change_bulk, to: 'payments#confirmable_change_bulk', as: :confirmable_change_bulk
  post :salary_detail_update_salaries, to: 'salary_details#update_bulk', as: :salary_detail_update_bulk
  resources :payments do
    collection do
      get :transfer, to: 'payments#transfer'
      get :view_history, to: 'payments#view_history'
      get :account_payment, to: 'payments#account_payment'
    end
  end
  resources :accounts do
    collection do
      get :account_balance, to: 'accounts#account_balance', as: :account_balance
      get :view_history, to: 'accounts#view_history'
    end
    patch :update_balance, on: :member
  end
  resources :logs
  resources :deals
  resources :investments do
    collection do
      get :view_history, to: 'investments#view_history'
    end
  end
  resources :loans do
    collection do
      get :view_history, to: 'loans#view_history'
    end
  end
  resources :pos_settings do
    collection do
      get :databases, to: 'pos_settings#databases'
      patch :update_expiry_date, to: 'pos_settings#update_expiry_date'
      patch :bulk_update_expiry_dates, to: 'pos_settings#bulk_update_expiry_dates'
      delete :destroy_database_setting, to: 'pos_settings#destroy_database_setting'
      get :email_settings, to: 'pos_settings#email_settings'
      patch :update_email_settings, to: 'pos_settings#update_email_settings'
      post :send_test_email, to: 'pos_settings#send_test_email'
      post :clear_email_retries, to: 'pos_settings#clear_email_retries'
      get :email_preview, to: 'pos_settings#email_preview'
      get :email_preview_pdf, to: 'pos_settings#email_preview_pdf'
      post :send_daily_report, to: 'pos_settings#send_daily_report'
      get :backup_settings, to: 'pos_settings#backup_settings'
      patch :update_backup_settings, to: 'pos_settings#update_backup_settings'
      post :test_backup_connection, to: 'pos_settings#test_backup_connection'
      post :clear_backup_aws, to: 'pos_settings#clear_backup_aws'
      post :run_backup, to: 'pos_settings#run_backup'
      get :media_storage, to: 'pos_settings#media_storage'
      patch :update_media_storage, to: 'pos_settings#update_media_storage'
      post :test_media_storage, to: 'pos_settings#test_media_storage'
      post :clear_media_storage, to: 'pos_settings#clear_media_storage'
      get :database_transfer, to: 'pos_settings#database_transfer'
      post :export_database, to: 'pos_settings#export_database'
      get :download_database, to: 'pos_settings#download_database'
      post :import_database, to: 'pos_settings#import_database'
      get :api_tokens, to: 'pos_settings#api_tokens'
      post :create_api_token, to: 'pos_settings#create_api_token'
      patch :revoke_api_token, to: 'pos_settings#revoke_api_token'
    end
  end
  # Add this line within your routes block
  get 'pos_settings/databases', to: 'pos_settings#databases', as: :pos_settings_databases

  # Monthly subscription management — System Operator only. Namespaced to avoid
  # colliding with the singular subscription_path (dashboard#subscription).
  namespace :system_operator do
    resources :companies, only: %i[index new create show edit update destroy], param: :company_type do
      member { post :retry_build }
    end
    resources :subscriptions, only: %i[index show edit update] do
      member do
        patch :activate
        patch :deactivate
        patch :renew
      end
      resources :payments, only: %i[index create destroy], controller: 'subscription_payments' do
        collection { post :record_payment }
        member do
          patch :mark_paid
          delete :remove_payment
        end
      end
    end

    # Subscription invoices (each monthly bill is an invoice document).
    resources :invoices, only: %i[index show] do
      collection do
        get :bulk # bulk PDF of the currently filtered set (paid / unpaid / ...)
      end
      member do
        patch :mark_paid
        patch :mark_unpaid
      end
    end
  end
  resources :ledger_books do
    collection do
      get :transfer, to: 'ledger_books#transfer'
      get :view_history, to: 'ledger_books#view_history'
      get :combine, to: 'ledger_books#combine_ledger'
      get :combine_ledger_with_items, to: 'ledger_books#combine_ledger_with_items'
      get :pending_bills, to: 'ledger_books#pending_bills'
      post :update_mazdoori_rent, to: 'ledger_books#update_mazdoori_rent'
    end
    member do
      get :show_combine_ledger_with_items, to: 'ledger_books#show_combine_ledger_with_items'
      post :create_payment
    end
  end
  resources :materials
  resources :productions
  # Daily production: runs of a production formula, each booked as a
  # Production settlement whose lines move the stock (DailyProduction).
  resources :daily_productions
  # Raw Material Stock Log (StockLogsController), under Production. Products'
  # stock changes are the Stock Logs page under Products.
  get 'stock_logs/raw_materials', to: 'stock_logs#raw_materials', as: :raw_materials_stock_logs
  resources :daily_sales do
    collection do
      get :analytics
      get :view_history, to: 'daily_sales#view_history'
    end
  end
  resources :products do
    collection do
      get 'get_product_data'
      post :serial_check
      get :view_history, to: 'products#view_history'
      post :bulk_update_price
    end
  end
  resources :product_sub_categories do
    collection do
      get :analytics
      get :view_history, to: 'product_sub_categories#view_history'
    end
  end
  resources :product_categories
  resources :purchase_sale_items
  resources :purchase_sale_details do
    collection do
      get 'day_out'
      get 'return'
      get 'purchase_sale_details_return'
      get :view_history, to: 'purchase_sale_details#view_history'
      get :analytics
      get :dynamic_pdf, to: 'purchase_sale_details#dynamic_pdf'
      post 'change_background_color'
    end
  end


  resources :mobile_shop_product_purchases do
    collection do
      get "day_out"
      get "return"
      get "purchase_sale_details_return"
      get :view_history, to: 'mobile_shop_product_purchases#view_history'
      get :analytics
      get :dynamic_pdf, to: 'mobile_shop_product_purchases#dynamic_pdf'
    end
  end

  resources :mobile_shop_product_sales do
    collection do
      get "day_out"
      get "return"
      get "purchase_sale_details_return"
      get :view_history, to: 'mobile_shop_product_sales#view_history'
      get :analytics
      get :dynamic_pdf, to: 'mobile_shop_product_sales#dynamic_pdf'
    end
  end

  resources :map_images, only: [:new, :create]
  resources :plot_map_images

  resources :items do
    collection do
      get 'get_item_data'
      get :analytics
      get :view_history, to: 'items#view_history'
    end
  end
  resources :item_types do
    collection do
      get :analytics
      get :view_history, to: 'item_types#view_history'
    end
  end
  match 'get_item_type_products/:id', to: 'item_types#get_item_type_products', as: :item_type_products,
                                      via: %i[get post]
  resources :contacts
  resources :sys_users do
    collection do
      get :payable, to: 'sys_users#payable', as: :payable_sys_users
      get :receiveable, to: 'sys_users#receiveable', as: :receiveable
      get :customer, to: 'sys_users#customer', as: :customer
      get :supplier, to: 'sys_users#supplier', as: :supplier
      get :own, to: 'sys_users#own', as: :own
      get :sys_user_balance, to: 'sys_users#sys_user_balance', as: :sys_user_balance
      get :view_history, to: 'sys_users#view_history'
    end
    patch :update_balance, on: :member
  end

  resources :user_types
  resources :sticky_notes

  resources :cities do
    collection do
      get :download_cities_pdf_file
      get 'download_file', to: 'cities#download_file'
    end
  end
  resources :user_groups
  resources :sales
  resources :crm_summary
  # CRM Summary's Team Performance tab, its KPI drill-downs, and the monthly
  # KPI targets it measures against.
  scope path: 'crm-summary', as: :crm_summary do
    get 'analytics',       to: 'crm_summary#analytics',       as: :analytics
    get 'reports',         to: 'crm_summary#reports',         as: :reports
    get 'calendar_month',  to: 'crm_summary#calendar_month',  as: :calendar_month
    get 'calendar_day',    to: 'crm_summary#calendar_day',    as: :calendar_day
    get 'comparison',      to: 'crm_summary#comparison',      as: :comparison
    get 'dashboard',       to: 'crm_summary#dashboard',       as: :dashboard
    get 'today_followups', to: 'crm_summary#today_followups', as: :today_followups
    get   'team',          to: 'crm_summary#team',            as: :team
    get   'team/:kpi',     to: 'crm_summary#team_records',    as: :team_records
    get   'targets',       to: 'crm_summary#targets',         as: :targets
    patch 'targets',       to: 'crm_summary#save_targets',    as: :save_targets
    get   'stages',        to: 'crm_summary#stages',          as: :stages
    patch 'stages',        to: 'crm_summary#save_stages',     as: :save_stages
    get   'lead-response', to: 'crm_summary#lead_response',   as: :lead_response
    get   'lead-routing',  to: 'crm_summary#lead_routing',    as: :lead_routing
    patch 'lead-routing',  to: 'crm_summary#save_lead_routing', as: :save_lead_routing
  end
  # CRM Dangerous Zone (ICU): leads and follow-ups needing attention, and the
  # list behind each tile.
  get 'dangerous-zone',         to: 'crm_icu#index', as: :crm_icu
  get 'dangerous-zone/:bucket', to: 'crm_icu#show',  as: :crm_icu_bucket
  # CRM User Performance: one person's full picture (?user=&period=).
  get 'user-performance', to: 'crm_user_performance#show', as: :crm_user_performance
  # "Send PDF on WhatsApp": the PDF itself, sent from the company's linked
  # number through Evolution API (WhatsappDelivery). Before the share route,
  # which would otherwise read "deliveries" as a :document.
  get  'whatsapp-share/deliveries/:delivery', to: 'whatsapp_shares#delivery', as: :whatsapp_delivery
  # "Send ledger on WhatsApp" and the on-WhatsApp badge on the users and
  # staffs lists (WhatsappLedger).
  get  'whatsapp-share/ledger/:party/presence', to: 'whatsapp_shares#ledger_presence', as: :whatsapp_ledger_presence,
                                                constraints: { party: /sys_user|staff/ }
  post 'whatsapp-share/ledger/:party/:id',      to: 'whatsapp_shares#deliver_ledger', as: :whatsapp_ledger,
                                                constraints: { party: /sys_user|staff/, id: /\d+/ }
  post 'whatsapp-share/:document/:id/pdf',    to: 'whatsapp_shares#deliver',  as: :whatsapp_pdf
  # "Share on WhatsApp" on sale / purchase / expense / payment documents: builds
  # the message and redirects to wa.me (WhatsappShare).
  get 'whatsapp-share/:document/:id', to: 'whatsapp_shares#show', as: :whatsapp_share
  # Settings → WhatsApp: the company's numbers, each linked by QR (WhatsappNumber).
  resource :whatsapp_connection, path: 'settings/whatsapp', only: %i[show update]
  resources :whatsapp_numbers, path: 'settings/whatsapp/numbers', only: %i[create update destroy] do
    # An official number (WhatsApp Cloud API), for companies in the pilot.
    post :cloud, on: :collection, action: :create_cloud
    # Meta's Embedded Signup ("Connect WhatsApp"), WhatsappSignup.
    post :signup, on: :collection
    member do
      post   :link
      get    :status
      delete :unlink
      post   :restart
      post   :sync_history
      patch  :make_default
      patch  :cloud_token
      post   :finish_signup
      post   :register
      post   :calling
      # Voice calls on a QR-linked number (WaVoice): its calling link.
      post   :voice_link
      get    :voice_status
      delete :voice_unlink
      # Saved media: "Save older media" (WhatsappMediaBackfill) and its Pause.
      post   :save_media
      post   :pause_media
    end
  end
  # An official number's Meta message templates: list, submit for review, delete.
  get    'settings/whatsapp/numbers/:id/meta-templates', to: 'whatsapp_cloud_templates#index', as: :whatsapp_number_meta_templates
  post   'settings/whatsapp/numbers/:id/meta-templates', to: 'whatsapp_cloud_templates#create'
  delete 'settings/whatsapp/numbers/:id/meta-templates', to: 'whatsapp_cloud_templates#destroy'
  # Official numbers' approved Meta templates, and sending one (WhatsappCloudApi).
  get  'whatsapp-chats/cloud-templates', to: 'whatsapp_chats#cloud_templates', as: :whatsapp_chat_cloud_templates
  post 'whatsapp-chats/cloud-template',  to: 'whatsapp_chats#send_cloud_template', as: :whatsapp_chat_cloud_template
  # Voice calls on an official number (WhatsappCall); the browser carries the audio.
  get  'whatsapp-chats/calls/ringing', to: 'whatsapp_chats#ringing_calls', as: :whatsapp_chat_ringing_calls
  post 'whatsapp-chats/calls',         to: 'whatsapp_chats#start_call',    as: :whatsapp_chat_calls
  # The dock's Calls tab (WhatsappCallLog).
  get  'whatsapp-chats/calls',         to: 'whatsapp_chats#call_log'
  # Meta's call ids hold dots ("wacid.HBg…"), so no format suffix is read off them.
  scope 'whatsapp-chats/calls/:call_id', constraints: { call_id: %r{[^/]+} }, format: false do
    post 'answer', to: 'whatsapp_chats#answer_call', as: :whatsapp_chat_call_answer
    post 'accept', to: 'whatsapp_chats#accept_call', as: :whatsapp_chat_call_accept
    post 'reject', to: 'whatsapp_chats#reject_call', as: :whatsapp_chat_call_reject
    post 'hangup', to: 'whatsapp_chats#hangup_call', as: :whatsapp_chat_call_hangup
    get    'recording', to: 'whatsapp_chats#call_recording', as: :whatsapp_chat_call_recording
    delete 'recording', to: 'whatsapp_chats#delete_call_recording'
  end
  get  'whatsapp-chats/call-permission', to: 'whatsapp_chats#call_permission', as: :whatsapp_chat_call_permission
  post 'whatsapp-chats/call-permission', to: 'whatsapp_chats#request_call_permission'
  # Saved replies for the chat dock's composer (WhatsappTemplate).
  resources :whatsapp_templates, path: 'settings/whatsapp/templates', only: %i[create update destroy] do
    post :starters, on: :collection
    get :media, on: :member
  end
  # Inbox → WhatsApp: the chat dock as a full page (list beside the conversation).
  get  'inbox/whatsapp',          to: 'whatsapp_chats#inbox',    as: :whatsapp_inbox
  # The WhatsApp chat dock on the leads page: the linked number's chats.
  get  'whatsapp-chats',          to: 'whatsapp_chats#index',    as: :whatsapp_chats
  get  'whatsapp-chats/live',     to: 'whatsapp_chats#live_ticket', as: :whatsapp_chat_live
  get  'whatsapp-chats/messages', to: 'whatsapp_chats#messages', as: :whatsapp_chat_messages
  # Messages from before the gateway's, asked from the phone (WhatsappOlderMessages).
  post 'whatsapp-chats/older',    to: 'whatsapp_chats#ask_older', as: :whatsapp_chat_older
  get  'whatsapp-chats/older',    to: 'whatsapp_chats#older_answer'
  get  'whatsapp-chats/lookup',   to: 'whatsapp_chats#lookup',   as: :whatsapp_chat_lookup
  post 'whatsapp-chats/messages', to: 'whatsapp_chats#create'
  # "Send later" in the dock (WhatsappScheduling, WhatsappScheduledMessagesJob).
  get    'whatsapp-chats/scheduled',     to: 'whatsapp_chats#scheduled', as: :whatsapp_chat_scheduled
  post   'whatsapp-chats/scheduled',     to: 'whatsapp_chats#schedule'
  patch  'whatsapp-chats/scheduled/:id', to: 'whatsapp_chats#reschedule', as: :whatsapp_chat_scheduled_message, constraints: { id: /\d+/ }
  delete 'whatsapp-chats/scheduled/:id', to: 'whatsapp_chats#unschedule', constraints: { id: /\d+/ }
  post 'whatsapp-chats/reaction', to: 'whatsapp_chats#react',    as: :whatsapp_chat_reaction
  post 'whatsapp-chats/edit',     to: 'whatsapp_chats#edit',     as: :whatsapp_chat_edit
  post 'whatsapp-chats/unsend',   to: 'whatsapp_chats#unsend',   as: :whatsapp_chat_unsend
  post 'whatsapp-chats/forward',  to: 'whatsapp_chats#forward',  as: :whatsapp_chat_forward
  get  'whatsapp-chats/search',   to: 'whatsapp_chats#search',   as: :whatsapp_chat_search
  get  'whatsapp-chats/search/messages', to: 'whatsapp_chats#search_messages', as: :whatsapp_chat_search_messages
  post 'whatsapp-chats/media',    to: 'whatsapp_chats#media',    as: :whatsapp_chat_media
  post 'whatsapp-chats/voice',    to: 'whatsapp_chats#voice',    as: :whatsapp_chat_voice
  # The dock's sticker tab (WhatsappStickerSending).
  get    'whatsapp-chats/stickers',     to: 'whatsapp_chats#stickers', as: :whatsapp_chat_stickers
  post   'whatsapp-chats/stickers',     to: 'whatsapp_chats#add_sticker'
  get    'whatsapp-chats/stickers/:id', to: 'whatsapp_chats#sticker_image', as: :whatsapp_chat_sticker_image, constraints: { id: /\d+/ }
  delete 'whatsapp-chats/stickers/:id', to: 'whatsapp_chats#remove_sticker', constraints: { id: /\d+/ }
  post   'whatsapp-chats/sticker',      to: 'whatsapp_chats#send_sticker', as: :whatsapp_chat_sticker
  get  'whatsapp-chats/file/:id',  to: 'whatsapp_chats#file',     as: :whatsapp_chat_file
  # The composer's saved replies (WhatsappTemplate), fetched when first opened.
  get  'whatsapp-chats/templates', to: 'whatsapp_chats#templates', as: :whatsapp_chat_templates
  # The lead page's WhatsApp history card: a year, every linked number.
  get  'whatsapp-chats/lead/:lead_id', to: 'whatsapp_chats#lead_history', as: :whatsapp_lead_history
  # Evolution's webhooks for the dock's live updates (WhatsappLive). A Rack
  # endpoint: no login, no tenant switch, no body in the log. Called through a
  # lambda so code reloading in development picks up changes.
  post 'whatsapp-events', to: ->(env) { WhatsappEventsEndpoint.call(env) }
  # The wa_voice service's call and link events (WaVoice, voice calls on QR-linked numbers).
  post 'wa-voice-events', to: ->(env) { WaVoiceEndpoint.call(env) }
  post 'whatsapp-chats/read',     to: 'whatsapp_chats#read',     as: :whatsapp_chat_read
  post 'whatsapp-chats/archive',  to: 'whatsapp_chats#archive',  as: :whatsapp_chat_archive
  # Pinned chats and messages, shared by the company (WhatsappPinning).
  post 'whatsapp-chats/pin',      to: 'whatsapp_chats#pin',      as: :whatsapp_chat_pin
  post 'whatsapp-chats/pin/message', to: 'whatsapp_chats#pin_message', as: :whatsapp_chat_pin_message
  get  'whatsapp-chats/groups',   to: 'whatsapp_chats#groups',   as: :whatsapp_chat_groups
  get  'whatsapp-chats/participants', to: 'whatsapp_chats#participants', as: :whatsapp_chat_participants
  # The contact panel's "Groups in common" (WhatsappGroupMembers).
  get  'whatsapp-chats/common-groups', to: 'whatsapp_chats#common_groups', as: :whatsapp_chat_common_groups
  get  'whatsapp-chats/labelled', to: 'whatsapp_chats#labelled', as: :whatsapp_chat_labelled
  post 'whatsapp-chats/label',    to: 'whatsapp_chats#label',    as: :whatsapp_chat_label
  # The inbox's "Create lead" button on a chat whose number is not in the CRM.
  post 'whatsapp-chats/lead',     to: 'whatsapp_chats#make_lead', as: :whatsapp_chat_lead
  # "Save contact" (WhatsappContact), and on the phone too (WhatsappPhoneContacts).
  post 'whatsapp-chats/contact',  to: 'whatsapp_chats#save_contact', as: :whatsapp_chat_contact

  # Meta's Lead Ads webhook (FacebookLeadsEndpoint): GET verifies, POST
  # delivers leadgen events, and WhatsApp Cloud API events for official
  # numbers (WhatsappCloudEvents). A Rack endpoint: no login, no tenant
  # switch, no body in the log.
  match 'webhooks/facebook-leads', to: ->(env) { FacebookLeadsEndpoint.call(env) }, via: %i[get post]
  # Inbox → Messenger / Instagram (SocialInboxController), and the Pages that
  # feed them, Settings → Social inbox (SocialPagesController).
  get  'inbox/messenger', to: 'social_inbox#show', defaults: { channel: 'messenger' }, as: :messenger_inbox
  get  'inbox/instagram', to: 'social_inbox#show', defaults: { channel: 'instagram' }, as: :instagram_inbox
  get  'social-inbox/conversations', to: 'social_inbox#conversations', as: :social_conversations
  get  'social-inbox/conversations/:id/messages', to: 'social_inbox#messages', as: :social_conversation_messages
  post 'social-inbox/conversations/:id/messages', to: 'social_inbox#create'
  post 'social-inbox/conversations/:id/read', to: 'social_inbox#read', as: :social_conversation_read
  resources :social_pages, path: 'settings/social-inbox', only: %i[index create update destroy],
                           constraints: { id: /\d+/ } do
    get :connect, on: :collection
    post :sync, on: :member
  end
  # CRM → Lead Automations: Facebook Lead Ads / Google Sheets → CRM flows
  # (LeadFlowsController).
  resources :lead_flows, path: 'automations', only: %i[index create show update destroy],
                         constraints: { id: /\d+/ } do
    member do
      patch :toggle
      get :runs
      post :sync
      post :test
      post 'runs/:run_id/retry', action: :retry_run, as: :retry_run
      post 'runs/:run_id/sheet', action: :resend_sheet, as: :resend_sheet
      post 'sheet/create', action: :sheet_create, as: :sheet_create
      post 'sheet/pick', action: :sheet_pick, as: :sheet_pick
      post 'sheet/test', action: :sheet_test, as: :sheet_test
    end
    collection do
      get 'facebook/connect', action: :facebook_connect, as: :facebook_connect
      get 'facebook/callback', action: :facebook_callback, as: :facebook_callback
      get 'facebook/pages', action: :facebook_pages, as: :facebook_pages
      get 'facebook/forms', action: :facebook_forms, as: :facebook_forms
      delete 'facebook/accounts/:account_id', action: :facebook_disconnect, as: :facebook_disconnect
      get 'google/connect', action: :google_connect, as: :google_connect
      get 'google/callback', action: :google_callback, as: :google_callback
      get 'google/token', action: :google_token, as: :google_token
      delete 'google/accounts/:account_id', action: :google_disconnect, as: :google_disconnect
    end
  end
  # Public legal pages, given to Meta as the Lead Ads app's Privacy Policy /
  # Terms of Service URLs, so these paths must not move.
  get :privacy_policy, to: 'home#privacy_policy', as: :privacy_policy
  get :terms_and_conditions, to: 'home#terms_and_conditions', as: :terms_and_conditions
  get :terms, to: redirect('/terms_and_conditions')
  get :privacy, to: redirect('/privacy_policy')

  # The product sites' public blog (BlogsController), and where developers
  # write it (BlogPostsController, Developer Tools → Blog posts).
  get 'blogs',       to: 'blogs#index', as: :blogs
  get 'blogs/:slug', to: 'blogs#show',  as: :blog, constraints: { slug: /[a-z0-9-]+/i }
  get 'blog',        to: redirect('/blogs')
  resources :blog_posts, path: 'developer/blogs', except: :show do
    collection do
      post :preview
      post :images
    end
  end

  # Installable app (PwaController). The worker must sit at the root to
  # control the whole site.
  get 'manifest.webmanifest', to: 'pwa#manifest',       as: :pwa_manifest, format: false
  get 'service-worker.js',    to: 'pwa#service_worker', as: :pwa_service_worker, format: false

  # Push notifications (PushSubscriptionsController). open_lead is where a
  # notification click lands; it checks the company before opening the lead.
  post   'push_subscription', to: 'push_subscriptions#create',    as: :push_subscription
  delete 'push_subscription', to: 'push_subscriptions#destroy'
  post   'push_subscription/test', to: 'push_subscriptions#send_test', as: :test_push_subscription
  get    'push/lead',         to: 'push_subscriptions#open_lead', as: :push_open_lead

  # Sign in with QR. The public, polled endpoints are QrLogin::TicketsController
  # (no tenant filters); the pages are QrLoginsController. Tokens are 43-char
  # urlsafe base64, short codes 8 Crockford base32 characters.
  scope 'qr-login', as: 'qr_login' do
    constraints token: /[A-Za-z0-9_-]{43}/ do
      post 'tickets',              to: 'qr_login/tickets#create',  as: :tickets
      get  'tickets/:token',       to: 'qr_login/tickets#show',    as: :ticket
      post 'tickets/:token/claim', to: 'qr_login/tickets#claim',   as: :ticket_claim
      get  'a/:token',             to: 'qr_logins#approval',       as: :approval
      post 'a/:token/approve',     to: 'qr_logins#approve',        as: :approve
      post 'a/:token/deny',        to: 'qr_logins#deny',           as: :deny
      get  'l/:token',             to: 'qr_logins#link_confirm',   as: :link_confirm
      post 'l/:token',             to: 'qr_login/tickets#claim',   as: :link_claim
    end
    constraints code: /[0-9A-Za-z]{8}/ do
      get  'c/:code',              to: 'qr_logins#approval',       as: :code_approval
      post 'c/:code/approve',      to: 'qr_logins#approve',        as: :code_approve
      post 'c/:code/deny',         to: 'qr_logins#deny',           as: :code_deny
    end
    get  'session', to: 'qr_login/tickets#session_check', as: :session
    get  'scan',    to: 'qr_logins#scanner',               as: :scanner
    get  'code',    to: 'qr_logins#code',                  as: :code
    get  'link',    to: 'qr_logins#link',                  as: :link
    post 'link',    to: 'qr_logins#create_link',           as: :create_link
  end

  # Heartbeat from CRM pages; adds active time to crm_time_logs.
  post 'crm-time/ping', to: 'crm_time_logs#create', as: :crm_time_ping
  resources :purchase_summaries
  resources :expense_summaries

  resources :inventory_summary
  resources :sold_inventory_summary
  resources :installment_summary
    resources :crms do
    collection do
      get :view_history, to: 'crms#view_history'
      get :convert_to_sys_user
      get :dashboard
      get :filter_leads
      get :unassigned_leads
      post :bulk_assign_agent
    end
    member do
      patch :update_credit_status
      patch :update_deal_status
      patch :update_client_status  # Add this line
    end

  end
  resources :team_members, only: [:index] do
    collection do
      get :crm_data
      get :follow_ups
      post :add_team_members
    end
  end
  resources :notes, only: %i[create new]
  resources :follow_ups
  resources :countries
  resources :sale_closes do
    post 'calculate_sale_expense', on: :collection
  end
  resources :attendances do
    collection do
      get :show_staff, to: 'attendances#show_staff'
    end
  end
  # Mobile Shop worksheet only (see SalaryCalculationsController#ensure_mobile_shop).
  resources :salary_calculations, only: %i[index] do
    collection do
      patch :bulk_update
    end
  end

  resources :profit_reports
  resources :expense_types
  resources :expenses do
    collection do
      get :analytics
      get :view_history, to: 'expenses#view_history'
    end
  end
  resources :expense_vouchers do
    collection do
      get :analytics
      get :view_history, to: 'expense_vouchers#view_history'
    end
  end
  resources :expense_entry_vouchers do
    collection do
      get :analytics
    end
  end
  resources :pdf_templates
  resources :pdf_template_elements
  resources :sale_deals do
    collection do
      get :requested
      post :check_ms_no
      post :check_form_no
    end
  end
  resources :db_backup_files

  get 'home/index'
  get :about, to: 'home#about', as: :about
  get :solutions, to: 'home#solutions', as: :solutions
  get :contactus, to: 'home#contact', as: :contactus
  get :testimonials, to: 'home#testimonials', as: :testimonials

  # The businesses we are the tech partner of (ClientsController), and where
  # developers write their profiles (ClientProfilesController).
  get 'clients',       to: 'clients#index', as: :clients
  get 'clients/:slug', to: 'clients#show',  as: :client, constraints: { slug: /[a-z0-9-]+/i }
  resources :client_profiles, path: 'developer/clients', except: :show do
    collection do
      post :preview
      post :images
    end
  end

  get 'home/about'
  get 'home/contact'
  get 'home/solutions'
  get 'home/testimonials'
  
  # Serves the Bootstrap-free Tailwind view for POS tenants; see
  # DashboardController#index and ApplicationController#tailwind_shell?.
  get :dashboard, to: 'dashboard#index', as: :dashboard
  get :quick, to: 'dashboard#quick', as: :quick
  get :subscription, to: 'dashboard#subscription', as: :subscription
  get :monthly_subscription, to: 'dashboard#monthly_subscription', as: :monthly_subscription
  get :export, to: 'dashboard#export', as: :export
  get :raw_material, to: 'dashboard#raw_material', as: :raw_material
  get :stock_by_category, to: 'dashboard#stock_by_category', as: :stock_by_category
  get 'dashboard/calendar', to: 'dashboard#calendar', as: :dashboard_calendar
  get :pdf_download_for_psd, to: 'purchase_sale_details#pdf_download_for_psd'

  resources :bd_backups, only: [:index] do
    collection do
      post :import, as: :import
      get :export, as: :export
      get :download, as: :download
    end
  end

  # Custom sessions controller exists only to give the sign-in screen its own
  # Bootstrap-free layout; see Users::SessionsController.
  devise_for :users
  # For details on the DSL available within this file, see http://guides.rubyonrails.org/routing.html

  resources :users, except: :create do
    collection do
      post :create_user
      post :change_company_type
    end
  end

  resources :markers
  get 'reports/index'
  get 'reports/chart'
  get 'reports/day_out_report'
  get 'reports/full_year_report'
  get 'reports/full_month_report'
  get 'reports/full_monthly_report'
  get 'reports/full_day_report'
  get 'reports/day_check'
  get 'reports/sale_report'
  get 'reports/sale_report_analytics'
  get 'reports/stock_report'
  get 'reports/v2_stock_report'
  get 'reports/product_report'
  # The Product Report's "Add loss to <month> expense" / Update / Remove
  # (CarriedLoss): a previous month's loss as a report line under Expense.
  post 'reports/carry_product_report_loss', to: 'reports#carry_product_report_loss', as: :carry_product_report_loss
  delete 'reports/carried_losses/:id', to: 'reports#remove_carried_loss', as: :remove_carried_loss
  get 'reports/product_returns_report'

  get 'reports/chart_of_account'
  get 'reports/trial_balance'
  get 'reports/total_expense'
  get 'reports/project_expense'
  get 'reports/chart_of_account_report'

  get 'reports/trial_balance_users_payable'
  get 'reports/trial_balance_users_reciveable'
  get 'reports/trial_balance_users_nill'
  get 'reports/trial_balance_staffs_payable'
  get 'reports/trial_balance_staffs_reciveable'
  get 'reports/trial_balance_staffs_nill'
  get 'reports/trial_balance_accounts'
  get 'reports/trial_balance_expense_reciveable'
  get 'reports/trial_balance_purchase_reciveable'
  get 'reports/trial_balance_sale_payable'
  get 'reports/trial_balance_salary'
  get 'reports/six_trial_balance'
  post 'reports/custom_date_report'
  get 'reports/purchase_audit_report'
  get 'reports/sale_audit_report'
  get 'reports/cash_in_hand_audit_report'
  
  resources :max_permits, only: [:index, :show]
  post :read_all, to: 'application#read_all'
  post :is_completed, to: 'follow_ups#is_completed'

  get :read_follow_up, to: 'application#read_follow_up'

  post :bulk_import_data, to: 'bulk_imports#bulk_import_data'
  post :bulk_import_sys_user, to: 'bulk_imports#bulk_import_sys_user'
  post :bulk_import_for_expense_entries, to: 'bulk_imports#bulk_import_for_expense_entries'

  post :bulk_import_tower_products, to: 'bulk_imports#bulk_import_tower_products'
  post :bulk_import_tower_products, to: 'bulk_imports#bulk_import_tower_products'

  post :bulk_delete_data, to: 'bulk_imports#bulk_delete_data'
  post :bulk_restore_data, to: 'bulk_imports#bulk_restore_data'

  post :creates, to: 'creates#create'



  resources :order_sales do
    collection do
      get :biller, to: 'order_sales#biller'
      get :auto_print, to: 'order_sales#auto_print'
      get :print_bulk, to: 'order_sales#print_bulk'
      get :view_history, to: 'order_sales#view_history'
      get :dynamic_pdf, to: 'order_sales#dynamic_pdf'
      get :booking_reciept, to: 'order_sales#booking_reciept'
      get :booking_confirm_receipt, to: 'orders#booking_confirm_receipt'
      get :booking_form_print, to: 'orders#booking_form_print'
    end
    member do
      get :transfer, to: 'order_sales#transfer'
      get :booking_print, to: 'order_sales#booking_print'
      get :booking_cancel, to: 'order_sales#booking_cancel'
    end
  end

  resources :order_purchases do
    collection do
      get :biller, to: 'order_purchases#biller'
      get :auto_print, to: 'order_purchases#auto_print'
      get :print_bulk, to: 'order_purchases#print_bulk'
      get :view_history, to: 'order_purchases#view_history'
      get :dynamic_pdf, to: 'order_purchases#dynamic_pdf'
      get :booking_reciept, to: 'order_purchases#booking_reciept'
      get :booking_confirm_receipt, to: 'orders#booking_confirm_receipt'
      get :booking_form_print, to: 'orders#booking_form_print'
    end
    member do
      get :transfer, to: 'order_purchases#transfer'
      get :booking_print, to: 'order_purchases#booking_print'
      get :booking_cancel, to: 'order_purchases#booking_cancel'
    end
  end

  resources :application do
    member do
      delete :delete_image_attachment
    end
  end
  resources :reports, only: %i[index chart sale_report v2_stock_report stock_report product_report]

  resources :staffs do
    collection do
      get :payable, to: 'staffs#payable', as: :payable
      get :receiveable, to: 'staffs#receiveable', as: :receiveable
      get :dasti, to: 'staffs#dasti', as: :dasti
      get :view_history, to: 'staffs#view_history'
    end
    member do
      get :salary_info
      get :salary_wage_rate_info
    end
    patch :update_balance, on: :member
  end

  resources :salaries do
    member do
      get :edit_advance
      get :show_advance
      get :edit_loan
      get :show_loan
    end
    collection do
      get :work_detail
      get :loan
      get :advance
      get :advance_all
      get :analytics
      get :view_history, to: 'salaries#view_history'
    end
  end


  resources :dashboard, only: :index
  root to: 'home#index'

  # Taxi still uses purchase_sale_details; there is no v2 twin. Old bookmarks and
  # views that pointed at /v2/<tenant>/purchase_sale_details land on the flat list.
  tenant_psd_redirect = lambda do |_params, req|
    target = '/purchase_sale_details'
    req.query_string.present? ? "#{target}?#{req.query_string}" : target
  end
  get '/v2/:tenant/purchase_sale_details', to: redirect(tenant_psd_redirect),
      constraints: { tenant: /taxi|pos/ }

  legacy_taxi_psd_index_redirect = lambda do |_params, req|
    target = '/purchase_sale_details'
    req.query_string.present? ? "#{target}?#{req.query_string}" : target
  end
  get '/taxi/purchase_sale_details',
      to: redirect(legacy_taxi_psd_index_redirect),
      constraints: ->(req) { req.path == '/taxi/purchase_sale_details' }

  legacy_taxi_psd_new_redirect = lambda do |_params, req|
    target = '/purchase_sale_details/new'
    req.query_string.present? ? "#{target}?#{req.query_string}" : target
  end
  get '/taxi/purchase_sale_details/new',
      to: redirect(legacy_taxi_psd_new_redirect),
      constraints: ->(req) { req.path == '/taxi/purchase_sale_details/new' }

  legacy_taxi_psi_redirect = lambda do |_params, req|
    target = '/purchase_sale_items'
    req.query_string.present? ? "#{target}?#{req.query_string}" : "#{target}?sale=true"
  end
  get '/taxi/purchase_sale_items',
      to: redirect(legacy_taxi_psi_redirect),
      constraints: ->(req) { req.path == '/taxi/purchase_sale_items' }

  tenant_orders_flat_redirect = lambda do |target|
    lambda do |_params, req|
      req.query_string.present? ? "#{target}?#{req.query_string}" : target
    end
  end
  get '/taxi/sale_orders', to: redirect(tenant_orders_flat_redirect.call('/sale_orders'))
  get '/taxi/purchase_orders', to: redirect(tenant_orders_flat_redirect.call('/purchase_orders'))
  get '/taxi/attendances/show_staff', to: redirect(tenant_orders_flat_redirect.call('/attendances/show_staff'))
  get '/pos/attendances/show_staff', to: redirect(tenant_orders_flat_redirect.call('/attendances/show_staff'))

  # Shared tenant routes: /taxi/... is canonical; /pos/... serves the same
  # Taxi:: controllers for moc-pos views and path helpers (pos_products_path).
  tenant_namespace = proc do
      resources :remarks
      resources :products do
        collection do
          get 'get_product_data'
          get 'bulk_new'
          get :view_history, to: 'products#view_history'
          post :bulk_update_price
          post :bulk_create
        end
      end
      resources :items do
        collection do
          get 'get_item_data'
          get :analytics
          get :view_history, to: 'items#view_history'
        end
      end
      resources :item_types do
        collection do
          get :analytics
          get :view_history, to: 'item_types#view_history'
        end
      end
      resources :staffs do
        collection do
          get :payable, to: 'staffs#payable', as: :payable
          get :receiveable, to: 'staffs#receiveable', as: :receiveable
          get :dasti, to: 'staffs#dasti', as: :dasti
          get :view_history, to: 'staffs#view_history'
        end
        member do
          get :salary_info
          get :salary_wage_rate_info
        end
        patch :update_balance, on: :member
      end

      resources :orders do
        collection do
          get :biller, to: 'orders#biller'
          get :auto_print, to: 'orders#auto_print'
          get :print_bulk, to: 'orders#print_bulk'
          get :view_history, to: 'orders#view_history'
          get :dynamic_pdf, to: 'orders#dynamic_pdf'
          get :booking_reciept, to: 'orders#booking_reciept'
          get :booking_confirm_receipt, to: 'orders#booking_confirm_receipt'
          get :booking_form_print, to: 'orders#booking_form_print'
          get :apartment_booking_form_pdf, to: 'orders#apartment_booking_form_pdf'
          get :search_order_floor, to: 'orders#search_order_floor'
          get :booked_plot_report, to: 'orders#booked_plot_report'
        end
        member do
          get :transfer, to: 'orders#transfer'
          get :split_order, to: 'orders#split_order'
          get :delete_unpaid_installments, to: 'orders#delete_unpaid_installments'
          get :booking_print, to: 'orders#booking_print'
          get :booking_cancel, to: 'orders#booking_cancel'
          get :booking_pending, to: 'orders#booking_pending'
          get :allotment_letter, to: 'orders#allotment_letter'
        end
      end

      # The order screens since the order split: one table per side, one set of
      # routes per side, the actions Pos::OrdersController implements. The
      # `orders` routes above only redirect old links here.
      %i[sale_orders purchase_orders].each do |side|
        resources side do
          collection do
            get :biller
            get :auto_print
            get :print_bulk
            get :view_history
            get :dynamic_pdf
            get :booking_reciept
            # The list's bulk actions on the ticked rows.
            post :bulk_destroy
            post :bulk_restore
            post :bulk_really_destroy
          end
          member do
            get :transfer
            get :delete_unpaid_installments
            get :booking_print
            get :booking_cancel
            get :booking_pending
            get :allotment_letter
            patch :cancel_order
            # Delete archives; these act on an archived order.
            patch :restore
            delete :really_destroy
          end
        end
      end

      resources :sys_users do
        collection do
          get :payable, to: 'sys_users#payable', as: :payable_sys_users
          get :receiveable, to: 'sys_users#receiveable', as: :receiveable
          get :customer, to: 'sys_users#customer', as: :customer
          get :supplier, to: 'sys_users#supplier', as: :supplier
          get :own, to: 'sys_users#own', as: :own
          get :users_v2, to: 'sys_users#users_v2', as: :users_v2
          get :ledger_balance_adjust, to: 'sys_users#ledger_balance_adjust'

          get :sys_user_balance, to: 'sys_users#sys_user_balance', as: :sys_user_balance
          get :view_history, to: 'sys_users#view_history'
        end
        patch :update_balance, on: :member
      end

      resources :product_categories
      resources :product_groups
      resources :purchase_returns
      resources :sale_returns do
        collection do
          get :dynamic_pdf, to: 'sale_returns#dynamic_pdf'
        end
      end

      resources :product_sub_categories do
        collection do
          get :analytics
          get :view_history, to: 'product_sub_categories#view_history'
        end
      end

      resources :purchase_sale_details do
        collection do
          get 'day_out'
          get 'return'
          get 'purchase_sale_details_return'
          get :view_history, to: 'purchase_sale_details#view_history'
          get :analytics
          get :dynamic_pdf, to: 'purchase_sale_details#dynamic_pdf'
          post :change_background_color
          post :assign_taxi_route_driver
          post :update_taxi_route_payment_status
        end
      end

      resources :purchase_details do
        collection do
          get 'day_out'
          get 'return'
          get 'purchase_details_return'
          get :view_history, to: 'purchase_details#view_history'
          get :analytics
          get :dynamic_pdf, to: 'purchase_details#dynamic_pdf'
        end
      end

      resources :sale_details do
        collection do
          get 'day_out'
          get 'return'
          get 'sale_details_return'
          get :view_history, to: 'sale_details#view_history'
          get :analytics
          get :dynamic_pdf, to: 'sale_details#dynamic_pdf'
        end
      end

      resources :ledger_books do
        collection do
          get :transfer, to: 'ledger_books#transfer'
          get :view_history, to: 'ledger_books#view_history'
          get :combine, to: 'ledger_books#combine_ledger'
          get :combine_ledger_with_items, to: 'ledger_books#combine_ledger_with_items'
          post :update_mazdoori_rent, to: 'ledger_books#update_mazdoori_rent'
        end
      end

      resources :staff_ledger_books do
        collection do
          get :transfer, to: 'staff_ledger_books#transfer'
          get :view_history, to: 'staff_ledger_books#view_history'
          get :analytics
          get :salary_sheet
        end
      end

      resources :attendances do
        collection do
          get :show_staff, to: 'attendances#show_staff'
        end
      end
      resources :crms do
        collection do
          get :view_history, to: 'crms#view_history'
          get :convert_to_sys_user
        end
      end
      resources :expense_types
      resources :expenses do
        collection do
          get :analytics
          get :view_history, to: 'expenses#view_history'
        end
      end

      resources :expense_vouchers do
        collection do
          get :analytics
          get :view_history, to: 'expense_vouchers#view_history'
        end
      end
      resources :expense_entry_vouchers do
        collection do
          get :analytics
        end
      end
      resources :expense_entries do
        collection do
          get :view_history, to: 'expense_entries#view_history'
          get :analytics
        end
      end

      resources :salaries do
        member do
          get :edit_advance
          get :show_advance
          get :edit_loan
          get :show_loan
        end
        collection do
          get :work_detail
          get :loan
          get :advance
          get :advance_all
          get :analytics
          get :view_history, to: 'salaries#view_history'
        end
      end
      
      resources :salary_details do
        collection do
          get :vehicle, to: 'salary_details#index_vehicle'
          get :khakar, to: 'salary_details#index_khakar'
          get :nakasi, to: 'salary_details#index_nakasi'
          get :pather, to: 'salary_details#index_batha'
          get :khakar_full, to: 'salary_details#index_khakar_full'
          get :advance_all
          get :analytics
          get :view_history, to: 'salary_details#view_history'
        end
      end
      get :users_v2, to: 'sys_users#users_v2', as: :users_v2      
      get :salary_detail_edit_salaries, to: 'salary_details#edit_bulk', as: :salary_detail_edit_bulk
      get :confirm_index, to: 'payments#confirm_index', as: :confirm_index
      post :confirmable_change, to: 'payments#confirmable_change', as: :confirmable_change
      post :confirmable_change_bulk, to: 'payments#confirmable_change_bulk', as: :confirmable_change_bulk
      post :salary_detail_update_salaries, to: 'salary_details#update_bulk', as: :salary_detail_update_bulk
      

  end
  namespace :taxi, &tenant_namespace
  namespace :pos, module: 'taxi', &tenant_namespace
  # -----------------------------------------------------------------------------------------------
  # Namespaced routes for different business types
  # -----------------------------------------------------------------------------------------------
  # This block creates similar sets of routes under different namespaces
  # to cater to various business types like 'hscheme', 'pos', 'batamega', etc.
  # -----------------------------------------------------------------------------------------------
  namespaces = %w[taxi pos]

  # Old /v2/<type>/<slug> addresses of the flat pages (the flattened_* block at
  # the top) 301 to the plain /<slug>, keeping the format and the query string.
  # They cover bookmarks, browser history and every link still built with
  # send("v2_#{type}_..._path").
  #
  # GET only, and declared BEFORE `namespace :v2` (moc-pos declares them last,
  # after deleting the /v2 twins): base keeps those routes for their helpers
  # and for create/update/destroy, so a later redirect would never be reached.
  # :id is digits only so /v2/<type>/leads/board and other collection actions
  # without a plain address still reach the namespace below.
  old_v2_type = { type: Regexp.union(namespaces) }
  to_flat = lambda do |path|
    redirect(status: 301) do |params, req|
      params = params.symbolize_keys
      target = Kernel.format(path, params)
      target += ".#{params[:format]}" if params[:format].present?
      req.query_string.present? ? "#{target}?#{req.query_string}" : target
    end
  end
  flat_zerobase_slugs.each do |slug|
    get "/v2/:type/#{slug}", to: to_flat.call("/#{slug}"), constraints: old_v2_type
  end
  get '/v2/:type/purchases', to: to_flat.call('/purchases'), constraints: old_v2_type
  get '/v2/taxi/sales_invoices', to: redirect(flattened_sales_invoices_redirect)
  get '/v2/taxi/sales_invoices/new', to: redirect(new_flattened_sales_invoice_redirect)
  get '/v2/taxi/purchase_sale_items', to: redirect(legacy_taxi_psi_redirect)
  get '/v2/:type/purchase_sale_items', to: to_flat.call('/purchase_sale_items'), constraints: old_v2_type
  %w[sale_returns sale_settlements purchase_returns purchase_settlements].each do |slug|
    get "/v2/taxi/#{slug}", to: to_flat.call("/#{slug}")
  end
  flat_collection_actions.each do |slug, actions|
    actions.each do |action|
      get "/v2/:type/#{slug}/#{action}", to: to_flat.call("/#{slug}/#{action}"), constraints: old_v2_type
    end
  end
  %w[expenses expense_vouchers payments].each do |slug|
    get "/v2/:type/#{slug}/new", to: to_flat.call("/#{slug}/new"), constraints: old_v2_type
  end
  (flat_member_slugs + %w[sys_users]).each do |slug|
    get "/v2/:type/#{slug}/new",      to: to_flat.call("/#{slug}/new"),          constraints: old_v2_type
    get "/v2/:type/#{slug}/:id/edit", to: to_flat.call("/#{slug}/%<id>s/edit"), constraints: old_v2_type.merge(id: /\d+/)
    get "/v2/:type/#{slug}/:id",      to: to_flat.call("/#{slug}/%<id>s"),      constraints: old_v2_type.merge(id: /\d+/)
  end

  namespace :v2 do
    namespaces.each do |namespace|
      namespace namespace.to_sym do
        resources :logs
        resources :analytics
        resources :records

        resources :sales, only: [:index], controller: '/v2/zerobase/sales' do
          collection do
            get :dashboard
            # Orders tab payload: SaleOrder/PurchaseOrder rather than the sales tree.
            get :orders_dashboard
            get :calendar_month
          end
        end
        resources :purchase_summaries, only: [:index], controller: '/v2/zerobase/purchase_summaries' do
          collection do
            get :dashboard
            get :calendar_month
          end
        end
        resources :product_summaries, only: [:index], controller: '/v2/zerobase/product_summaries'
        resources :expense_summaries, only: [:index], controller: '/v2/zerobase/expense_summaries' do
          collection do
            get :dashboard
            get :calendar_month
          end
        end
        # The voucher-side expense summary (expense entries by voucher).
        resources :expense_voucher_summaries, only: [:index], controller: '/v2/zerobase/expense_voucher_summaries'
        resources :accounts_summaries, only: [:index], controller: '/v2/zerobase/accounts_summaries' do
          collection do
            get :dashboard
            get :calendar_month
          end
        end
        resources :contract_summaries, only: [:index], controller: '/v2/zerobase/contract_summaries'
        resources :staff_summaries, only: [:index], controller: '/v2/zerobase/staff_summaries' do
          collection do
            get :dashboard
            get :calendar_month
          end
        end
        resources :user_summaries, only: [:index], controller: '/v2/zerobase/user_summaries' do
          collection do
            get :dashboard
            get :calendar_month
          end
        end
        resources :crm_summary, only: [:index], controller: '/v2/zerobase/crm_summary' do
          collection do
            get :calendar_month
            get :calendar_day
            get :comparison
            get :dashboard
            get :today_followups
          end
        end

        resources :reports do
          collection do
            get 'download_file', to: 'reports#download_file'
            delete :delete_file
          end

          member do
            patch :restore
            delete :really_destroy
          end
        end
        
        resources :item_types do
          collection do
            get 'download_file', to: 'cities#download_file'
            delete :delete_file
          end

          member do
            patch :restore
            delete :really_destroy
          end
        end

        # Cold storage: the gate entry/pass ("without racking") and the storage
        # receipt/issue ("with racking"). Views live in app/views/v2/coldstorage.
        resources :order_inwards do
          collection do
            get :download_file
            get :lot_options
            get :duplicate_challan
            delete :delete_file
          end
          member do
            patch :restore
            delete :really_destroy
          end
        end

        resources :order_outwards do
          collection do
            get :download_file
            get :lot_options
            get :lot_stock
            delete :delete_file
          end
          member do
            patch :restore
            delete :really_destroy
          end
        end

        resources :cold_storage_inwards do
          collection do
            get :download_file
            get :stock_report
            get :arti_bill_list
            get :stock_by_party
            delete :delete_file
          end
          member do
            get :rent_bill
            patch :restore
            delete :really_destroy
          end
        end

        resources :cold_storage_outwards do
          collection do
            get :download_file
            get :lot_stock
            get :lot_options
            delete :delete_file
          end
          member do
            get :nakasi
            patch :reprice
            patch :restore
            delete :really_destroy
          end
        end

        resources :call_logs do
          collection do
            get 'download_file', to: 'call_logs#download_file'
            delete :delete_file
          end
          member do
            patch :restore
            delete :really_destroy
          end
        end

        # CRM > Notes: every lead's notes in one listing (V2::Zerobase::NotesController).
        resources :notes do
          collection do
            get 'download_file', to: 'notes#download_file'
            delete :delete_file
          end
          member do
            patch :restore
            delete :really_destroy
          end
        end

        resources :remarks do
          collection do
            get 'download_file', to: 'remarks#download_file'
            delete :delete_file
          end
        end

        resources :maintenances

        # batamega does not use the split purchase/sale vouchers, so it ships
        # no v2/batamega/{purchases,sales_invoices,*_returns} controllers or views.
        unless namespace == 'batamega'
          resources :purchases do
            collection do
              get :day_out
              # Purchase returns moved to the dedicated `purchase_returns` resource;
              # the old kind-based `return` action was retired from this controller.
              get :view_history
              get :analytics
              get :dynamic_pdf
              get 'download_file', to: 'purchases#download_file'
              delete :delete_file
            end
            member do
              patch :restore
              delete :really_destroy
            end
          end

          if namespace == 'taxi'
            # Bookmarks to v2/taxi/sales_invoices open the legacy sale book.
            get 'sales_invoices',
                to: redirect { |_params, req|
                  qs = Rack::Utils.parse_query(req.query_string)
                  qs['sale'] = 'true'
                  target = '/purchase_sale_details'
                  rest = qs.to_query
                  rest.present? ? "#{target}?#{rest}" : "#{target}?sale=true"
                }
          end

          resources :sales_invoices, controller: 'sales_invoices' do
            collection do
              get :day_out
              # Sale returns moved to the dedicated `sale_returns` resource; the old
              # kind-based `return` action was retired from this controller.
              get :view_history
              get :analytics
              get :dynamic_pdf
              get 'download_file', to: 'sales_invoices#download_file'
              delete :delete_file
            end
            member do
              patch :restore
              delete :really_destroy
            end
          end

          # Sale Returns live in their own table (split out of Sale); this is a
          # dedicated resource, so the index already shows returns — no `return`
          # collection action like sales_invoices needs.
          resources :sale_returns do
            collection do
              get :day_out
              # The return form's picker: what is still returnable, and its serials.
              get :returnable
              get :returnable_serials
              get :view_history
              get :analytics
              get :dynamic_pdf
              get 'download_file', to: 'sale_returns#download_file'
              delete :delete_file
            end
            member do
              patch :restore
              delete :really_destroy
            end
          end

          # Purchase Returns live in their own table (split out of Purchase); like
          # sale_returns, the index already shows returns — no `return` action.
          resources :purchase_returns do
            collection do
              get :day_out
              # The return form's picker: what is still returnable, and its serials.
              get :returnable
              get :returnable_serials
              get :view_history
              get :analytics
              get :dynamic_pdf
              get 'download_file', to: 'purchase_returns#download_file'
              delete :delete_file
            end
            member do
              patch :restore
              delete :really_destroy
            end
          end

          # Damage / Settlement, one list per menu: Sales -> sale_settlements,
          # Purchase -> purchase_settlements. Both are the Settlement model;
          # the controller sets the direction.
          %i[sale_settlements purchase_settlements].each do |document|
            resources document do
              collection do
                get :returnable
                get :returnable_serials
                get :related
                get 'download_file', to: "#{document}#download_file"
                delete :delete_file
              end
              member do
                patch :restore
                delete :really_destroy
              end
            end
          end
        end

        resources :cities do
          collection do
            get 'download_file', to: 'cities#download_file'
            delete :delete_file
          end

          member do
            patch :restore
            delete :really_destroy
          end
        end

        resources :user_types do
          collection do
            get 'download_file', to: 'user_types#download_file'
            delete :delete_file
          end

          member do
            patch :restore
            delete :really_destroy
          end
        end

        resources :accounts do
          collection do
            get 'download_file', to: 'accounts#download_file'
            delete :delete_file
          end
          patch :update_balance, on: :member

          member do
            get :analytics
            patch :restore
            delete :really_destroy
          end
        end

        resources :account_types do
          collection do
            get 'download_file', to: 'account_types#download_file'
            delete :delete_file
          end

          member do
            patch :restore
            delete :really_destroy
          end
        end

        resources :departments do
          collection do
            get 'download_file', to: 'departments#download_file'
            delete :delete_file
          end

          member do
            patch :restore
            delete :really_destroy
          end
        end

        resources :keepr_accounts do
          collection do
            get :analytics
            get :download_cities_pdf_file
            get 'download_file', to: 'keepr_accounts#download_file'
            get :trial_balance_keepr
            get :trial_balance_account
            get :trial_balance_print
            get :profit_and_loss_keepr
            get :balance_sheet_keepr
            get :cash_flow_keepr         
            delete :delete_file
          end

          member do
            patch :restore
            delete :really_destroy
          end
        end

        resources :keepr_journals do
          collection do
            get :analytics
            get :download_cities_pdf_file
            get :ledger_keepr
            get 'download_file', to: 'cities#download_file'
            delete :delete_file
          end

          member do
            patch :restore
            delete :really_destroy
          end
        end
        
        resources :countries do
          collection do
            get 'download_file', to: 'countries#download_file'
            delete :delete_file
          end

          member do
            patch :restore
            delete :really_destroy
          end
        end

        resources :csv_templates do
          collection do
            get 'download_file', to: 'csv_templates#download_file'
            delete :delete_file
          end
          member do
            get :load_defaults
            patch :restore
            delete :really_destroy
          end
        end


        resources :pdf_templates do
          collection do
            get 'download_file', to: 'pdf_templates#download_file'
            delete :delete_file
          end
          member do
            get :load_defaults
            patch :restore
            delete :really_destroy
          end
        end

         resources :user_groups do
          collection do
            get 'download_file', to: 'user_groups#download_file'
            delete :delete_file
          end
          member do
            patch :restore
            delete :really_destroy
          end
        end

        resources :deal_types do
          collection do
            get 'download_file', to: 'deal_types#download_file'
            delete :delete_file
          end
          member do
            patch :restore
            delete :really_destroy
          end
        end

        resources :follow_ups do
          collection do
            get 'download_file', to: 'follow_ups#download_file'
            delete :delete_file
          end
          member do
            patch :restore
            delete :really_destroy
          end
        end

        resources :task_types do
          collection do
            get 'download_file', to: 'task_types#download_file'
            delete :delete_file
          end
          member do
            patch :restore
            delete :really_destroy
          end
        end

        resources :lead_statuses do
          collection do
            get 'download_file', to: 'lead_statuses#download_file'
            delete :delete_file
          end
          member do
            patch :restore
            delete :really_destroy
          end
        end

        resources :lead_sources do
          collection do
            get 'download_file', to: 'lead_sources#download_file'
            delete :delete_file
          end
          member do
            patch :restore
            delete :really_destroy
          end
        end

        resources :lead_projects do
          collection do
            get 'download_file', to: 'lead_projects#download_file'
            delete :delete_file
          end
          member do
            patch :restore
            delete :really_destroy
          end
        end

        resources :leads do
          collection do
            get 'download_file', to: 'leads#download_file'
            delete :delete_file
            get :unassigned_leads
            get :next_code
            get :check_duplicate
            post :bulk_update_status
            get :search_lead_names
            get :search_archived_lead_names
            get :search_agent_names
            post :bulk_assign_agent
            post :auto_assign
            # The lead board (V2::Concerns::LeadBoard).
            get :board
            get :board_cards
            patch :reorder_board_columns
          end
          member do
            patch :restore
            delete :really_destroy
            patch :move_card
            patch :update_deal_status
            patch :update_client_status
            patch :update_assigned_to
            get :convert_to_sys_user
            get :activity_calendar
            get :activity_panel
            post :add_activity
            patch :toggle_follow_up
          end
        end

        resources :client_statuses do
          collection do
            get 'download_file', to: 'client_statuses#download_file'
            delete :delete_file
          end
          member do
            patch :restore
            delete :really_destroy
          end
        end

        resources :team_members, only: [:index, :show, :create, :destroy] do
          collection do
            get :crm_data
            get :follow_ups
          end
        end

        resources :complaints

        resources :pools, controller: '/v2/zerobase/pools' do
          collection do
            get :download_file
            delete :delete_file
          end
          member do
            patch :restore
            delete :really_destroy
            post :add_members
            delete :remove_member
            patch :toggle_status
          end
        end

        resources :profit_reports, controller: '/v2/zerobase/profit_reports' do
          collection do
            get :download_file
            delete :delete_file
          end
          member do
            patch :restore
            delete :really_destroy
            patch :recalculate
          end
        end

        resources :contracts do
          collection do
            get 'download_file', to: 'contracts#download_file'
            delete :delete_file
          end
          member do
            post :add_version
            patch :restore
            delete :really_destroy
          end
        end
        resources :contract_types do
          collection do
            get 'download_file', to: 'contract_types#download_file'
            delete :delete_file
          end
          member do
            patch :restore
            delete :really_destroy
          end
        end

        resources :users do
          collection do
            get 'download_file', to: 'users#download_file'
            delete :delete_file
          end
          member do
            get :load_defaults
            patch :restore
            delete :really_destroy
          end
        end

        resources :pdf_template_elements do
          collection do
            get 'download_file', to: 'pdf_template_elements#download_file'
            delete :delete_file
          end
          member do
            get :load_defaults
            patch :restore
            delete :really_destroy
          end
        end

        resources :sys_users do
          resources :contracts, only: %i[index new create]
          collection do
            get 'download_file', to: 'sys_users#download_file'
            delete :delete_file
            get :payable, to: 'sys_users#payable', as: :payable
            get :receiveable, to: 'sys_users#receiveable', as: :receiveable
            get :customer, to: 'sys_users#customer', as: :customer
            get :supplier, to: 'sys_users#supplier', as: :supplier
            get :own, to: 'sys_users#own', as: :own
            get :users_v2, to: 'sys_users#users_v2', as: :users_v2
            get :ledger_balance_adjust, to: 'sys_users#ledger_balance_adjust'
            get :sys_user_balance, to: 'sys_users#sys_user_balance', as: :sys_user_balance
            get :view_history, to: 'sys_users#view_history'
          end
          member do
            get :analytics
            patch :restore
            delete :really_destroy
          end
        end


        resources :expense_types do
          collection do
            get 'download_file', to: 'expense_types#download_file'
            delete :delete_file
          end
          patch :update_balance, on: :member

          member do
            patch :restore
            delete :really_destroy
          end
        end

        resources :expense_vouchers do
          collection do
            get 'download_file', to: 'expense_vouchers#download_file'
            get :tree_children
            delete :delete_file
          end
          patch :update_balance, on: :member

          member do
            patch :restore
            delete :really_destroy
          end
        end

        resources :expenses do
          collection do
            get 'download_file', to: 'expenses#download_file'
            delete :delete_file
          end

          member do
            patch :restore
            delete :really_destroy
          end
        end

        resources :products do
          collection do
            get 'download_file', to: 'products#download_file'
            delete :delete_file
            # The form's live "title already exists" check (JSON).
            get :title_check
          end
          member do
            get :load_defaults
            patch :restore
            delete :really_destroy
            # The Mismatch tab's Buffer column (products.buffer_qty).
            patch :apply_buffer
          end
        end
        # Every stock change of every product (ProductStockLog).
        resources :product_stock_logs, only: [:index], controller: '/v2/zerobase/product_stock_logs'

        resources :items do
          collection do
            get 'download_file', to: 'products#download_file'
            delete :delete_file
          end
          member do
            get :load_defaults
            patch :restore
            delete :really_destroy
          end
        end

        resources :product_categories do
          collection do
            get 'download_file', to: 'product_categories#download_file'
            delete :delete_file
          end
          member do
            get :load_defaults
            patch :restore
            delete :really_destroy
          end
        end

        resources :product_sub_categories do
          collection do
            get 'download_file', to: 'product_sub_categories#download_file'
            delete :delete_file
          end
          member do
            get :load_defaults
            patch :restore
            delete :really_destroy
          end
        end

        resources :staffs do
          resources :contracts, only: %i[index new create]
          collection do
            get 'download_file', to: 'staffs#download_file'
            delete :delete_file
            get :payable, to: 'staffs#payable', as: :payable
            get :receiveable, to: 'staffs#receiveable', as: :receiveable
            get :dasti, to: 'staffs#dasti', as: :dasti
            get :staff_balance, to: 'staffs#staff_balance', as: :staff_balance
          end
          member do
            get :analytics
            get :salary_info
            get :salary_wage_rate_info
            patch :restore
            delete :really_destroy
          end
          patch :update_balance, on: :member
        end

        resources :payments do
          collection do
            get 'download_file', to: 'payments#download_file'
            get :only_credit, to: 'payments#only_credit', as: :only_credit
            get :only_debit, to: 'payments#only_debit', as: :only_debit
            delete :delete_file
            get :transfer, to: 'payments#transfer'
            get :account_payment, to: 'payments#account_payment'
          end
          member do
            patch :restore
            delete :really_destroy
          end
          patch :update_balance, on: :member
        end

        resources :staff_ledger_books do
          collection do
            get 'download_file', to: 'staff_ledger_books#download_file'
            get :only_credit, to: 'staff_ledger_books#only_credit', as: :only_credit
            get :only_debit, to: 'staff_ledger_books#only_debit', as: :only_debit
            get :trial_balance, to: 'staff_ledger_books#trial_balance', as: :trial_balance
            delete :delete_file
            get :transfer, to: 'staff_ledger_books#transfer'
            get :account_payment, to: 'staff_ledger_books#account_payment'
          end
          member do
            patch :restore
            delete :really_destroy
            post :create_payment
          end
          patch :update_balance, on: :member
        end

        resources :staff_ledger_books do
          collection do
            get :transfer, to: 'staff_ledger_books#transfer'
            get :view_history, to: 'staff_ledger_books#view_history'
            get :analytics
            get :salary_sheet
          end
        end

        resources :ledger_books do
          collection do
            get 'download_file', to: 'ledger_books#download_file'
            get :only_credit, to: 'ledger_books#only_credit', as: :only_credit
            get :only_debit, to: 'ledger_books#only_debit', as: :only_debit
            get :trial_balance, to: 'ledger_books#trial_balance', as: :trial_balance
            delete :delete_file
            get :transfer, to: 'ledger_books#transfer'
            get :account_payment, to: 'ledger_books#account_payment'
          end
          member do
            patch :restore
            delete :really_destroy
            post :create_payment
          end
          patch :update_balance, on: :member
        end

        resources :product_stocks do
          collection do
            get 'download_file', to: 'product_stocks#download_file'
            delete :delete_file
          end
          member do
            patch :restore
            delete :really_destroy
          end
        end
      end
    end
  end
end
