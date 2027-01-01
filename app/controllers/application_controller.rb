class ApplicationController < ActionController::Base
  before_action :authenticate_user!, except: [:subscription, :monthly_subscription]
  protect_from_forgery with: :exception
  before_action :set_paper_trail_whodunnit
  before_action :set_company_type
  before_action :set_pos_setting
  before_action :default_accees
  before_action :shrink_session_stored_urls
  after_action :set_request_referrer
  before_action :get_request_referrer
  before_action :set_current_user
  before_action :check_subscription, except: %i[subscription monthly_subscription]

  # v2_route("v2_#{type}_..._path"): a v2 route helper by name (see the concern).
  include V2Route
  # Reports tab: saved export listing, download_file, delete_file.
  include ExportFiles
  # The branches the user may use and the request reads (after the tenant's
  # connection and the user are set above).
  include BranchAccess
  # How far back the user may see sales and purchases (HistoryLimits), read
  # after the tenant's PosSetting above.
  include HistoryAccess

  helper_method :wicked_image_active_storage_workaround
  helper_method :admin_name_on_nav
  helper_method :check_display_name_for_nav
  helper_method :super_admin_company_name
  helper_method :pos_setting_sys_type
  helper_method :check_system_type
  helper_method :pos_setting_is_qr
  helper_method :tailwind_shell?
  helper_method :pos_setting_is_sms
  helper_method :pos_setting_display_name
  helper_method :check_display_name
  helper_method :tab_title
  helper_method :check_expiry_date
  helper_method :export_tray_items
  helper_method :number_to_words
  helper_method :send_sms
  helper_method :send_sms_english
  helper_method :send_sms_urdu

  helper_method :check_can_create
  helper_method :check_can_read
  helper_method :check_can_update
  helper_method :check_can_delete
  helper_method :check_can_download_csv
  helper_method :check_can_download_pdf
  helper_method :check_can_accessed
  helper_method :check_is_hidden
  helper_method :check_can_import_export
  helper_method :check_can_send_email
  helper_method :module_permission_for
  helper_method :check_is_hidden_by_module
  helper_method :pos_type_batha
  helper_method :navigation_counts
  
  include PublicActivity::StoreController
  # Rails 7.1 compatibility for the wicked_pdf renders' `layout: 'pdf.html'` /
  # `template: '….pdf.erb'` names; see the module.
  include LegacyPdfRendering
  # Every `render pdf:` runs wkhtmltopdf in Sidekiq. After LegacyPdfRendering,
  # so its template-name fixes still apply (see the concern).
  include BackgroundPdf
  # "Send PDF on WhatsApp": a PDF request carrying ?whatsapp_delivery= goes to
  # WhatsApp instead of the browser.
  include WhatsappPdfDelivery
  # Sets ActiveStorage::Current.url_options from the request. Without it the
  # Disk service cannot build a blob #url (the service_url shim's non-PDF
  # branch) and raises "Cannot generate URL … please set url_options".
  include ActiveStorage::SetCurrent
  helper V2::Zerobase::DmsRoutesHelper

  rescue_from CanCan::AccessDenied do |exception|
    respond_to do |format|
      format.json { head :forbidden, content_type: 'text/html' }
      format.html { redirect_to dashboard_url, alert: exception.message }
      format.js   { head :forbidden, content_type: 'text/html' }
    end
  end

  # An expired session is not a crash.
  #
  # `protect_from_forgery with: :exception` raises InvalidAuthenticityToken, and
  # with no handler that reached the user as a full red stack trace on submit —
  # with their filled-in form lost behind it and nothing saying what to do. It
  # happens in ordinary use: a /new page left open while the session is replaced
  # (signing in again elsewhere, a cleared cookie, a dev-server restart) carries
  # a token that no longer matches, and submitting it fails here.
  #
  # The form itself is fine and the tokens are rendered correctly, so the honest
  # response is "your session expired, sign in again", not a 500. Reproduced and
  # verified against exactly that sequence.
  rescue_from ActionController::InvalidAuthenticityToken do
    reset_session
    respond_to do |format|
      format.json { head :unprocessable_entity, content_type: 'text/html' }
      format.js   { head :unprocessable_entity, content_type: 'text/html' }
      format.html do
        redirect_to new_user_session_path,
                    alert: 'Your session expired before that form was submitted. ' \
                           'Please sign in and try again.'
      end
    end
  end

  # Rows per page: the ?limit= on the request, else the per-controller value
  # stored in PosSetting, else the default.
  #
  # The fallback was 5, which is not a page of a table — the expense entries
  # listing opened showing five of 693 rows. 25 is the smallest size the picker
  # now offers (ApplicationHelper::PER_PAGE_OPTIONS), so the default and the
  # options agree.
  #
  # The value is capped. It reaches Kaminari's .per() straight from the query
  # string, so ?limit=100000000 was a request to build one page of the whole
  # table — an easy way to exhaust memory on any index in the app. A stored
  # setting is trusted (an admin chose it); only the URL is clamped.
  DEFAULT_PER_PAGE = 25
  MAX_PER_PAGE = 1000

  def set_per_page_pagination
    # A non-numeric or non-positive ?limit= falls through to the default rather
    # than being clamped: "abc".to_i and "0".to_i are both 0, and passing that
    # to .per() renders a table with no rows at all. The old code passed the
    # raw string to Kaminari, which coerced garbage to its own default; this
    # keeps that behaviour explicit.
    from_params = params[:limit].presence&.to_i
    from_params = nil unless from_params&.positive?

    @custom_pagination =
      from_params&.clamp(1, MAX_PER_PAGE) ||
      @pos_setting&.custom_pagination&.dig(controller_name) ||
      DEFAULT_PER_PAGE
  end

  # Cookie session store is capped at 4KB; Ransack filter URLs on the sale book
  # list were being stored whole in session[:referrer] / [:redirect_url] and blew
  # past that after PDF export or heavy search.
  # Store path + query only. Rebuilding scheme://host dropped a non-default
  # port (localhost:3010) and sent Save to Apache on port 80.
  SESSION_STORED_URL_MAX_BYTES = 900

  def shrink_session_stored_urls
    %i[referrer redirect_url].each do |key|
      val = session[key]
      next if val.blank?

      compacted = compact_url_for_session(val)
      session[key] = compacted if compacted != val
    end
  end

  def set_request_referrer
    return if skip_request_referrer_storage?

    ref = request.referrer
    return if ref.blank?

    session[:referrer] = compact_url_for_session(ref)
  end

  def skip_request_referrer_storage?
    request.format.pdf? || request.format.csv? ||
      params[:sale_submit].present? || params[:purchase_submit].present? ||
      params[:csv].present? || params[:export_token].present?
  end

  def store_session_redirect_url!(url)
    return if url.blank?

    session[:redirect_url] = url.to_s.match?(/[?&]print=/) ? nil : compact_url_for_session(url)
  end

  def compact_url_for_session(url)
    str = url.to_s
    return str if str.blank?

    uri = URI.parse(str)
  rescue URI::InvalidURIError, ArgumentError
    return str.byteslice(0, SESSION_STORED_URL_MAX_BYTES)
  else
    path = uri.path.presence || '/'
    path = "/#{path}" unless path.start_with?('/')
    if uri.query.present?
      qs = Rack::Utils.parse_query(uri.query)
      qs.except!('q')
      qs.reject! { |k, _| k.start_with?('q[') }
      qs.reject! { |k, _| k.match?(/purchase_sale_detail_ids/) }
      qs.reject! { |k, _| k.match?(/\Acommit\z|\Alimit\z/) }
      qs.reject! { |k, _| k.match?(/\Asale_submit\z|\Apurchase_submit\z|\Acsv\z/) }

      # Sale/purchase book: never keep filter params in session — only flags.
      if path.include?('purchase_sale_details') || path.include?('purchase_sale_items')
        qs = qs.slice('sale', 'return', 'date', 'alert')
      end

      query = qs.to_query
      str = query.present? ? "#{path}?#{query}" : path
    else
      str = path
    end

    str = path if str.bytesize > SESSION_STORED_URL_MAX_BYTES
    str.bytesize > SESSION_STORED_URL_MAX_BYTES ? str.byteslice(0, SESSION_STORED_URL_MAX_BYTES) : str
  end

  def get_request_referrer
    unless (request.referrer.to_s.include? 'edit') || (request.referrer.to_s.include? 'new')
      return session[:referrer].to_s
    end
    ''
  end

  def after_sign_in_path_for(_resource)
    # A phone that opened a QR approval link while signed out goes back to it.
    # Only QR paths: every other stored location (Devise records one on any
    # page hit while signed out) is still ignored, as before.
    stored = stored_location_for(:user).to_s
    return stored if stored.start_with?('/qr-login/')


    # A phone that opened a QR approval link while signed out goes back to it.
    # Only QR paths: every other stored location (Devise records one on any
    # page hit while signed out) is still ignored, as before.
    stored = stored_location_for(:user).to_s
    return stored if stored.start_with?('/qr-login/')

    dashboard_index_path
  end

  def admin_name_on_nav

    return 'MunshiOnClick' unless @pos_setting

    # Display name, then the company's own name. It used to fall straight to
    # "Welcome To MunshiOnClick Family" whenever display_name was blank, so a
    # company that only filled in Name never saw its name in the header.
    @pos_setting.brand_name.presence || "Welcome To MunshiOnClick Family"
  end

  def check_display_name_for_nav(pos_setting)

    return 'MunshiOnClick' unless pos_setting

    pos_setting.brand_name.presence || "Welcome To MunshiOnClick Family"

  end

  def check_expiry_date(pos_setting)

    if pos_setting.present? and pos_setting.expiry_date? and (pos_setting.expiry_date - 30.day) < DateTime.now
      pos_setting.expiry_date.strftime('Soon : %d/%b/%Y at %I:%M%p')
    elsif pos_setting.present? and pos_setting.expiry_date?
      pos_setting.expiry_date.strftime(': %d/%b/%Y at %I:%M%p')
    else
      'Hosting Expiry Date : Unlimted'
    end
  end

  # The navbar's Downloads list: this user's background PDF exports in this
  # company (ExportStore.user_exports), newest first, as the JSON
  # export_tray.js renders. ExportsController#index returns the same list for
  # the tray's polling. Rendered inside the navbar on every page, so a broken
  # file under storage/exports must hide the list, not take the page down.
  def export_tray_items
    return [] unless current_user

    ExportStore.user_exports(super_admin_company_name, current_user.id).map do |export|
      ready = export['state'] == 'ready'
      {
        token: export['token'],
        title: export['title'],
        format: export['format'] || 'pdf',
        count: export['count'],
        state: export['state'],
        percent: ready ? 100 : export['percent'].to_i,
        phase: export['phase'],
        error: export['error'],
        queued_at: export['queued_at'],
        finished_at: export['finished_at'],
        download_url: (export_download_path(export['token'], filename: export_url_filename(export)) if ready)
      }
    end
  rescue StandardError => e
    Rails.logger.warn("[export_tray_items] #{e.class}: #{e.message}")
    []
  end

  # The cosmetic last segment of an export's download URL (see the
  # export_download route): what the browser names the file when printing an
  # inline PDF. Slashes would split the segment.
  def export_url_filename(export_or_title, format = nil)
    title, format = if export_or_title.is_a?(Hash)
                      [export_or_title['filename'].presence || export_or_title['title'], export_or_title['format']]
                    else
                      [export_or_title, format]
                    end
    "#{title.to_s.gsub(%r{[/\\]+}, '-').squish.presence || 'export'}.#{format.presence || 'pdf'}"
  end
  helper_method :export_url_filename

  # extra_settings is a free-text box on the user forms writing to a json
  # column, so the submitted string has to become a Hash.
  #
  # Both user controllers used to do that with eval(), which EXECUTES the field
  # as Ruby in the server process — the same hole company_switch_options above
  # documents and avoids for company_list. Typing ordinary prose into the box
  # (the lorem-ipsum a seeded form carries) raised
  #   NameError: undefined local variable or method `exercita'
  # which is eval reaching for a bare word as a variable; a crafted value runs
  # arbitrary code rather than merely crashing.
  #
  # PARSED, never evaluated. JSON first, then the legacy Ruby-hash spelling
  # ({"k" => v}) that existing rows were saved in, converted textually to JSON
  # rather than executed. Anything that is not a Hash is kept as the raw text,
  # so the model rather than a 500 decides what to do with it, and blank clears
  # the column.
  def parse_extra_settings(raw)
    return nil if raw.blank?
    return raw unless raw.is_a?(String)

    parsed = nil
    [raw, raw.gsub('=>', ':')].each do |candidate|
      parsed = JSON.parse(candidate)
      break
    rescue JSON::ParserError
      next
    end

    parsed.is_a?(Hash) ? parsed : raw
  end

  def super_admin_company_name
    # Falls back to the user's OWN company_type.
    #
    # User#superAdmin walks created_by_id to find the owning super admin, so it
    # returns nil for any user whose created_by_id is nil. Callers use the
    # result as a directory name (ExportStore, the Reports tab), and a nil
    # there raised for those users. company_type is set on the user record
    # itself regardless of the created_by_id chain, and is the same value the
    # super admin would have given.
    if current_user&.super_admin?
      current_user&.company_type
    else
      current_user&.superAdmin&.company_type || current_user&.company_type
    end
  end

  def pos_type_batha

    @pos_setting.present? && ['batha', 'Factory'].include?(@pos_setting.sys_type)
  end

  # Tenant types whose dashboard#index still needs the Bootstrap shell.
  # This list only picks the shell. Which partial renders is decided in
  # dashboard/index.html.erb.
  #
  # Off this list, and therefore on the Tailwind shell (dashboard_tailwind.css):
  # POS, plus batha, ColdStorage and Dealer (kiln, cold-storage and CRM
  # dashboards), HousingScheme, Tower and Taxi. Those render the same frame as
  # POS — summary cards, analytics and the financial calendar — so they need the
  # dza-*, fc-* and ss-menu rules that live only in that build. Leaving them
  # here loaded the new markup against application.css and the sections below
  # the KPI cards came out unstyled.
  SPECIALISED_DASHBOARD_SYS_TYPES = %w[
    batamega Draw FastFood CustomClear industry MobileShop CameraShop Factory
    SaleMan PhoneShop
    OilStation
  ].freeze

  # Controller/action pairs converted to Tailwind and verified Bootstrap-free.
  # Everything omitted here keeps the Bootstrap shell it has always had.
  # Pages on the Tailwind shell for BATHA tenants only. These templates
  # branch on sys_type — the crew wage books render _index_factory* partials
  # for Factory tenants, and edit/new render a different form outside batha —
  # and only the batha branches are converted. Moving the actions for every
  # tenant would put the unconverted Bootstrap branches on a shell without
  # Bootstrap.
  TAILWIND_BATHA_PAGES = {
    # edit / new / advance_all / index live in TAILWIND_PAGES for every tenant.
    'salary_details' => %w[index_batha index_khakar index_nakasi index_vehicle show]
  }.freeze

  TAILWIND_PAGES = {
    # Branches and the stock moved between them.
    'branches' => %w[index show new create edit update],
    # Sales / purchase history limits (HistoryLimitsController).
    'history_limits' => %w[edit update],
    'stock_transfers' => %w[index new create show edit update],
    # Restaurant screens. Printed tickets use layouts/restaurant_print.
    'restaurant/floor' => %w[show],
    'restaurant/orders' => %w[new show],
    'restaurant/bills' => %w[new create],
    'restaurant/kitchen' => %w[index],
    'restaurant/attendance' => %w[show],
    'restaurant/openings' => %w[show],
    'restaurant/reports' => %w[show sales bills dishes waiters payments tables losses staff_hours],
    'restaurant/settings' => %w[show update],
    'restaurant/dining_areas' => %w[new create edit update],
    'restaurant/tables' => %w[new create edit update],
    'system_operator/subscriptions' => %w[index show edit],
    'system_operator/companies' => %w[index new create show edit update destroy],
    'system_operator/subscription_payments' => %w[index],
    # Developer Tools > Email Settings and API Tokens. create_api_token renders the api_tokens
    # view (the new token is shown once, not redirected), so it needs the same
    # shell.
    # System Settings: :new renders the same form and stays on Bootstrap, as in
    # moc-pos; the rest were rebuilt Bootstrap-free.
    'pos_settings' => %w[index show edit databases email_settings api_tokens create_api_token backup_settings database_transfer],
    # Invoice list and the single printable invoice. `bulk` is deliberately
    # absent: its HTML branch renders a print sheet, not an app screen, and its
    # PDF branch never takes this path (tailwind_shell? is html-only anyway).
    'system_operator/invoices' => %w[index show],
    'sales' => %w[index],
    'v2/zerobase/crm_summary' => %w[index],
    # /crm-summary: the Team Performance tab, its KPI drill-downs and the
    # monthly targets page.
    'crm_summary' => %w[index analytics reports team team_records targets stages lead_response lead_routing],
    'crm_icu' => %w[index show],
    'crm_user_performance' => %w[show],
    # CRM → Lead Automations (Facebook Lead Ads / Google Sheets → CRM).
    'lead_flows' => %w[index show],
    # Settings → WhatsApp: the company's numbers, settings and saved replies.
    'whatsapp_connections' => %w[show],
    # Inbox → WhatsApp (the chat dock as a full page).
    'whatsapp_chats' => %w[inbox],
    'purchase_summaries' => %w[index],
    'expense_summaries' => %w[index],
    'inventory_summary' => %w[index],
    # ---- Expenses, payroll, money ledgers and users, from moc-pos ----
    'expense_entries' => %w[index],
    'expense_entry_vouchers' => %w[index],
    'loans' => %w[index new edit],
    'investments' => %w[index new edit],
    'salaries' => %w[loan advance index advance_all new create],
    'salary_details' => %w[index edit_bulk advance_all new create edit update],
    'staffs' => %w[dasti payable receiveable],
    'staff_ledger_books' => %w[transfer],
    'ledger_books' => %w[new],
    'users' => %w[show edit],
    'helps' => %w[index],
    'sms' => %w[index],
    # ---- The purchase/sale module, from moc-pos ----
    # The order screens since the order split (pos/orders renders them).
    'pos/sale_orders' => %w[index show],
    'pos/purchase_orders' => %w[index show],
    'taxi/sale_orders' => %w[index show],
    'taxi/purchase_orders' => %w[index show],
    # Customer / Supplier directories and the contact page. #new stays on
    # Bootstrap: its template was not converted.
    'pos/sys_users' => %w[customer supplier show edit payable receiveable],
    'taxi/sys_users' => %w[customer supplier show edit payable receiveable],
    'taxi/purchase_sale_details' => %w[index new edit],
    'taxi/purchase_sale_items' => %w[index],
    # Production Block Types: :index plus the .js.erb dialogs it opens and the
    # lazily-fetched analytics pane (listed for the HTML case only).
    'production_block_types' => %w[index show new edit analytics],
    # The split invoice lists. Routed through the per-business-type subclass,
    # so matched on the v2/pos path; their per-type copies keep Bootstrap.
    'v2/pos/purchases' => %w[index],
    'v2/pos/sale_returns' => %w[index],
    'v2/pos/purchase_returns' => %w[index new],
    'v2/taxi/purchases' => %w[index],
    'v2/taxi/sale_returns' => %w[index],
    'v2/taxi/purchase_returns' => %w[index new],
    'v2/taxi/sales_invoices' => %w[index],
    # Sales / Purchase / Products Summary: the routes name the zerobase
    # controllers directly, so the key is the zerobase path.
    'v2/zerobase/sales' => %w[index],
    'v2/zerobase/purchase_summaries' => %w[index],
    'v2/zerobase/product_summaries' => %w[index],
    # Production formulas, daily production, and the raw-material stock log.
    'productions' => %w[index new show edit update],
    'daily_productions' => %w[index new create show edit update],
    'stock_logs' => %w[raw_materials],
    # Warranties In & Out, and the per-serial lists of each side.
    'product_warranties' => %w[index],
    'purchase_warranties' => %w[index new create edit update],
    'sale_warranties' => %w[index new create edit update],
    # The analytical reports, max-permit approvals and the property sale deals.
    'reports' => %w[chart trial_balance total_expense chart_of_account sale_report stock_report product_report],
    'max_permits' => %w[index],
    # Personal sticky-notes board. The page is self-contained (crm-page chrome +
    # vanilla drag/resize in sticky_notes.js); the old jQuery UI board only
    # ever ran on the Bootstrap shell.
    'sticky_notes' => %w[index],
    # Staff attendance register (AttendancesController). v1-only — list, show
    # and the mark/edit form all move to the Tailwind CRM shell. Cocoon Add /
    # Remove is handled by crm_scaffold.js inside .crm-page.
    'attendances' => %w[index show_staff show new edit],
    # Monthly salary worksheet (lunch / OT manual; balance derived).
    'salary_calculations' => %w[index bulk_update],
    # Payment confirmation queue (PaymentsController#confirm_index). v1-only —
    # no v2 equivalent — so the v1 template is what users reach. Only this
    # action moves; the rest of payments stays on the shell it has.
    'payments' => %w[confirm_index],
    'sale_deals' => %w[index new edit show],
    # The summaries on the shared summary hero, range picker and PDF
    # (V2::Analytics::SummaryRange). The routes name the zerobase controllers
    # directly, so the key is the zerobase path even though the URL reads
    # /v2/<type>/... . Only :index: the JSON actions render no view.
    'v2/zerobase/accounts_summaries' => %w[index],
    'v2/zerobase/expense_summaries' => %w[index],
    'v2/zerobase/expense_voucher_summaries' => %w[index],
    'v2/zerobase/staff_summaries' => %w[index],
    'v2/zerobase/user_summaries' => %w[index],
    'v2/zerobase/contract_summaries' => %w[index],
    # Kiln daily books — the Pathair (moulding), Khakar (carrying) and Nakasi
    # (unloading) lists for batha tenants: the three lists, every entry form and
    # the detail pages. The forms' arithmetic (daily_book_update and friends in
    # common.js, which only the Bootstrap shell loads) is ported to
    # app/assets/dashboard/kiln_forms.js. PDF / email branches render through
    # wicked_pdf with request.format = 'pdf', which tailwind_shell? excludes.
    'daily_books' => %w[index index_khakar index_nakasi
                        new edit show
                        new_khakar edit_khakar stock_new_khakar stock_edit_khakar show_khakar
                        new_nakasi edit_nakasi
                        production_report total_production_report],
    # The legacy CRM contacts index (SysUser records) — a different table from
    # v2 leads, converted in place.
    'crms' => %w[index],
    # Daily sales / cash out register (v1 DailySalesController).
    'daily_sales' => %w[index],
  }.freeze

  # CRM index pages, matched by CONTROLLER CLASS rather than by path.
  #
  # config/initializers/dynamic_controllers.rb generates a subclass of each
  # V2::Zerobase::* controller for every tenant module (currently %w[pos]), so
  # these routes resolve to controller_path "v2/pos/deal_types", not
  # "v2/zerobase/deal_types". Listing the base classes here keeps the pages on
  # the Tailwind shell no matter which module names that initializer grows.
  #
  # They render the shared zerobase CRUD scaffold rebuilt Bootstrap-free on the
  # partials in app/views/v2/zerobase/shared/_crm_*; the plugins they used to
  # need (Alpine tabs, Chosen, bootstrap-table, Bootstrap dropdowns/modals) are
  # replaced by app/assets/dashboard/crm_scaffold.js.
  # Modules that stay on the Bootstrap shell but are skinned to match the
  # converted pages (body gets .crm-skin; see crm_components.css).
  #
  # leads is the one left. leads#show keeps the Bootstrap shell because its two
  # status selects, the completion checkbox and the follow-up / note composers
  # all run on jQuery and rails-ujs ($.ajax, remote: true, and
  # $().modal('show')), none of which loads on the Tailwind shell — moving it
  # would trade a cosmetic mismatch for four broken interactions. The skin
  # fixes the typeface, gutter and controls without touching its behaviour.
  #
  # sys_users, staffs and accounts used to be here. Their show pages are on the
  # Tailwind shell now (see TAILWIND_CRM_EXCLUDED_ACTIONS), so the skin would
  # never apply to them.
  CRM_SKINNED_BASE_CONTROLLERS = %w[
    V2::Zerobase::LeadsController
  ].freeze

  TAILWIND_CRM_BASE_CONTROLLERS = %w[
    V2::Zerobase::DealTypesController
    V2::Zerobase::TaskTypesController
    V2::Zerobase::LeadStatusesController
    V2::Zerobase::LeadSourcesController
    V2::Zerobase::LeadProjectsController
    V2::Zerobase::ClientStatusesController
    V2::Zerobase::TeamMembersController
    V2::Zerobase::FollowUpsController
    V2::Zerobase::RemarksController
    V2::Zerobase::MaintenancesController
    V2::Zerobase::NotesController
    V2::Zerobase::LeadsController
    V2::Zerobase::PoolsController
    V2::Zerobase::ComplaintsController
    V2::Zerobase::UsersController
    V2::Zerobase::CitiesController
    V2::Zerobase::CountriesController
    V2::Zerobase::DepartmentsController
    V2::Zerobase::UserTypesController
    V2::Zerobase::UserGroupsController
    V2::Zerobase::SysUsersController
    V2::Zerobase::StaffsController
    V2::Zerobase::ProductsController
    V2::Zerobase::ProductCategoriesController
    V2::Zerobase::ProductSubCategoriesController
    V2::Zerobase::ProductStocksController
    V2::Zerobase::ProductStockLogsController
    V2::Zerobase::ReportsController
    V2::Zerobase::KeeprAccountsController
    V2::Zerobase::KeeprJournalsController
    V2::Zerobase::ProfitReportsController
    V2::Zerobase::ExpenseTypesController
    V2::Zerobase::ExpensesController
    V2::Zerobase::ExpenseVouchersController
    V2::Zerobase::ItemTypesController
    V2::Zerobase::ItemsController
    V2::Zerobase::AccountsController
    V2::Zerobase::AccountTypesController
    V2::Zerobase::ContractTypesController
    V2::Zerobase::CallLogsController
    V2::Zerobase::NotesController
    V2::Zerobase::OrderInwardsController
    V2::Zerobase::ColdStorageInwardsController
    V2::Zerobase::OrderOutwardsController
    V2::Zerobase::ColdStorageOutwardsController
    V2::Zerobase::PaymentsController
    V2::Zerobase::LedgerBooksController
    V2::Zerobase::StaffLedgerBooksController
    V2::Zerobase::CsvTemplatesController
    V2::Zerobase::PdfTemplatesController
    V2::Zerobase::PdfTemplateElementsController
    V2::Zerobase::OrderInwardsController
    V2::Zerobase::ColdStorageInwardsController
    V2::Zerobase::OrderOutwardsController
    V2::Zerobase::ColdStorageOutwardsController
    V2::Zerobase::PurchasesController
    V2::Pos::SettlementsController
  ].freeze
  # (Notes for the entries above live here: inside %w[] a "#" line is not a
  # comment but more words in the list.)
  #   V2::Zerobase::PurchasesController — /purchases, and /sales_invoices through
  #     SalesInvoicesController, which subclasses it. Only #index is converted
  #     (the purchase-returns list).
  #   V2::Pos::SettlementsController — Damage / Settlement (/sale_settlements,
  #     /purchase_settlements): the base of both, so the two lists and every
  #     tenant subclass match.

  # Actions on those controllers that render the converted templates.
  #
  # unassigned_leads ends in `render 'index'`, so it serves the Bootstrap-free
  # view and must get the Bootstrap-free shell with it — otherwise the page
  # renders the new markup against application.css and comes out unstyled.
  #
  # new/edit/show are here for the same reason. They render the same crm_*
  # partials as the list screens (crm_record_header, crm_card, crm_cols), but
  # used to take the Bootstrap branch below them, so the SAME markup came out
  # looking like a different app: Poppins instead of Inter, a .container-fluid
  # gutter the index does not have, the record title field in the Nastaliq
  # webfont common.scss puts on .urdu-font, and Chosen's grey pill on the
  # follow-up pickers. One shell for all four screens is what makes them match.
  #
  # transfer is payments' second form screen (move money between two accounts).
  # It renders the same crm_* partials as new/edit and would otherwise be the
  # one form in the module still on the Bootstrap shell.
  TAILWIND_CRM_ACTIONS = %w[index unassigned_leads lead_killer new edit show transfer].freeze

  # Record screens on those controllers that are NOT Bootstrap-free and so stay
  # on the Bootstrap shell, keyed by base controller (see
  # TAILWIND_CRM_BASE_CONTROLLERS for why the class rather than the path).
  #
  # leads#show is the only one. Its two status selects, the follow-up and note
  # composers and the completion checkbox all run on jQuery and rails-ujs
  # ($.ajax, remote: true, and composer modals opened with $().modal('show')),
  # none of which loads on the Tailwind shell — moving the page would trade a
  # cosmetic mismatch for four broken interactions.
  #
  # Its UI is up to date all the same: the markup is on the crm_* components
  # like every other record screen, and the "Shell parity" rules in
  # crm_components.css give any .crm-page still on this shell the index's font
  # and gutter. So it matches; it just gets there through CSS rather than by
  # swapping shells.
  TAILWIND_CRM_EXCLUDED_ACTIONS = {
    'V2::Zerobase::LeadsController' => %w[show],
    # sys_users#show, staffs#show and accounts#show are converted and run on the
    # Tailwind shell with the rest of their modules. What used to keep them here:
    #
    #   - Bootstrap collapse panels. Now shared/_crm_collapse_card, a native
    #     <details> that needs no plugin on either shell.
    #   - shared/_financial_analytics and _financial_calendar, built on the
    #     Bootstrap grid. Both are on the crm_* components now, and the day-cell
    #     rules from calender.scss (which ships only inside the Bootstrap
    #     application.css bundle) are ported into crm_components.css.
    #   - sys_users' profile modal, which used Bootstrap's modal plugin. It is a
    #     native <dialog> driven by dash_modal.js.
  }.freeze

  # True for pages served by the Bootstrap-free Tailwind shell.
  #
  # layouts/application.html.erb branches on this to serve a Tailwind <head>
  # (no Bootstrap, jQuery, select2 or bootstrap-table) for these pages only,
  # while every other page in the app keeps the shell it has always had.
  # Deliberately narrow — it checks the controller AND action, so no other
  # action on the same controller is affected.
  # Per-controller actions on the Tailwind shell beyond TAILWIND_CRM_ACTIONS,
  # keyed by base controller and matched on the ancestor chain, so the tenant
  # subclasses from dynamic_controllers count too.
  TAILWIND_CRM_EXTRA_ACTIONS = {
    # The lead board (V2::Concerns::LeadBoard): crm-page markup, lead_board.js.
    'V2::Zerobase::LeadsController' => %w[board],
    # Cold storage: gate entry/pass and storage receipt/issue (v2/coldstorage).
    'V2::Zerobase::OrderInwardsController' => %w[new edit create update show],
    'V2::Zerobase::ColdStorageInwardsController' => %w[new edit create update show],
    'V2::Zerobase::OrderOutwardsController' => %w[new edit create update show],
    'V2::Zerobase::ColdStorageOutwardsController' => %w[new edit create update show nakasi],
    # The split invoice, return and Damage / Settlement lists, forms and pages.
    # index is here, and not only in TAILWIND_PAGES, because that map is keyed
    # by controller_path and so only ever matched v2/pos/...: the per-type
    # subclasses (/v2/mobileshop/purchases ...) render the same converted list
    # and got the Bootstrap shell. tailwind_crm_template? still sends a type
    # with its own Bootstrap screens (kiln, plot, taxi, tower) to Bootstrap.
    # Sales invoices need no entry: V2::Pos::SalesInvoicesController inherits
    # Developer Tools → Blog posts (BlogPostsController).
    'blog_posts' => %w[index new create edit update],
    # Developer Tools → Client profiles (ClientProfilesController).
    'client_profiles' => %w[index new create edit update],
    # Inbox → Messenger / Instagram, and Settings → Social inbox.
    'social_inbox' => %w[show],
    'social_pages' => %w[index],
    # V2::Zerobase::PurchasesController and renders v2/zerobase templates.
    'V2::Pos::PurchasesController' => %w[index new edit show],
    'V2::Zerobase::PurchasesController' => %w[new edit show],
    'V2::Pos::SettlementsController' => %w[index new edit show],
    'V2::Pos::SaleReturnsController' => %w[index new edit show],
    'V2::Pos::PurchaseReturnsController' => %w[index new edit show],
    # create / update for a rejected save, which re-renders the form.
    'V2::Zerobase::ExpenseVouchersController' => %w[new edit create update],
    'V2::Zerobase::ExpensesController' => %w[new edit create update],
    'V2::Zerobase::PaymentsController' => %w[new edit create update transfer],
    'V2::Zerobase::LedgerBooksController' => %w[new edit create update transfer],
    'V2::Zerobase::StaffLedgerBooksController' => %w[transfer],
    'V2::Zerobase::PoolsController' => %w[new edit create update show],
    'V2::Zerobase::TeamMembersController' => %w[crm_data],
    # Not :show: sys_users#show stays on Bootstrap (see TAILWIND_CRM_EXCLUDED_ACTIONS).
    'V2::Zerobase::SysUsersController' => %w[new edit create update],
    'V2::Zerobase::KeeprAccountsController' => %w[
      trial_balance_keepr trial_balance_account
      profit_and_loss_keepr balance_sheet_keepr cash_flow_keepr
    ]
  }.freeze

  def tailwind_shell?
    return false unless request.format.html?

    if controller_name == 'dashboard' && action_name == 'index'
      return SPECIALISED_DASHBOARD_SYS_TYPES.exclude?(pos_setting_sys_type)
    end
    # Dealer tenants list loans on their own Bootstrap screen (loans/dealer).
    return false if controller_path == 'loans' && pos_setting_sys_type == 'Dealer'

    if TAILWIND_CRM_ACTIONS.include?(action_name) && tailwind_crm_controller?
      return !tailwind_crm_excluded_action? && tailwind_crm_template?
    end
    return tailwind_crm_template? if tailwind_crm_extra_action?

    return true if pos_setting_sys_type == 'batha' &&
                   TAILWIND_BATHA_PAGES.fetch(controller_path, []).include?(action_name)

    TAILWIND_PAGES.fetch(controller_path, []).include?(action_name)
  end

  # True when the template about to render for this action is the converted one
  # under app/views/v2/zerobase/.
  #
  # Being a subclass of a converted controller is not enough. Several sys types
  # ship their OWN copy of a module's screens -- app/views/taxi/ledger_books/,
  # app/views/coldstorage/ledger_books/, app/views/tower/products/ and about a
  # dozen more -- and _prefixes puts that copy ahead of the zerobase one, so the
  # tenant renders its own Bootstrap markup while inheriting the converted
  # controller. Without this check those pages get the Tailwind <head>, which
  # loads no Bootstrap, no jQuery and no select2, and the old markup comes out
  # unstyled with its dropdowns and tables dead.
  #
  # Asking the resolver which file wins is exact and needs no list to maintain:
  # convert a tenant's copy and it moves to the new shell on its own; add a new
  # tenant override and it keeps the old shell on its own. lookup_context caches
  # the resolution, so this costs one memoised lookup per request.
  #
  # A missing template (ActionView::MissingTemplate) means the action renders
  # something else entirely -- a redirect, a send_file, another template by
  # name. There is nothing to judge, so the shell is decided by the controller
  # alone, as it was before this check existed.
  # The cold-storage documents' converted templates live under
  # app/views/v2/coldstorage/<table>/, not v2/zerobase. Only these four: the
  # other v2/coldstorage directories (ledger books, invoices) are the vertical's
  # own Bootstrap copies.
  COLD_STORAGE_DOCUMENTS = %w[order_inwards order_outwards cold_storage_inwards cold_storage_outwards].freeze

  def tailwind_crm_template?
    return @tailwind_crm_template unless @tailwind_crm_template.nil?

    @tailwind_crm_template =
      begin
        identifier = lookup_context
                     .find_template({ 'create' => 'new', 'update' => 'edit' }.fetch(action_name, action_name),
                                    _prefixes, false, [], formats: [:html])
                     .identifier.to_s
        identifier.include?('/app/views/v2/zerobase/') ||
          # The split invoice / return / settlement screens' converted views.
          (tailwind_crm_extra_action? && identifier.include?('/app/views/v2/pos/')) ||
          (COLD_STORAGE_DOCUMENTS.include?(controller_name) && identifier.include?('/app/views/v2/coldstorage/'))
      rescue StandardError
        true
      end
  end

  # True when this controller is one of the converted CRM ones, or a
  # dynamically-generated tenant subclass of one (see
  # TAILWIND_CRM_BASE_CONTROLLERS).
  def tailwind_crm_controller?
    self.class.ancestors.any? do |klass|
      klass.is_a?(Class) && TAILWIND_CRM_BASE_CONTROLLERS.include?(klass.name)
    end
  end

  # True when this action is one of the record screens listed in
  # TAILWIND_CRM_EXCLUDED_ACTIONS, matched through the ancestor chain so the
  # tenant subclasses the dynamic_controllers initializer generates are covered
  # the same way tailwind_crm_controller? covers them.
  # True when this page keeps the Bootstrap shell but should be skinned to match
  # the converted screens. Matched on the ancestor chain for the same reason
  # tailwind_crm_controller? is: the running class is a V2::Pos::* subclass
  # generated by config/initializers/dynamic_controllers.rb.
  helper_method :crm_skinned_shell?
  def crm_skinned_shell?
    return false if tailwind_shell?

    self.class.ancestors.any? do |klass|
      klass.is_a?(Class) && CRM_SKINNED_BASE_CONTROLLERS.include?(klass.name)
    end
  end

  # crm_scaffold.js (tabs, selects, table filter, bulk) loads on the Tailwind shell.
  # A few .crm-page screens stay on Bootstrap — taxi Sale of the Day is one — and
  # need the same JS so bootstrap-table does not replace the CRM table chrome.
  helper_method :crm_scaffold_shell?
  def crm_scaffold_shell?
    return true if tailwind_shell?

    controller_path.in?(%w[taxi/purchase_sale_details taxi/purchase_sale_items]) && action_name == 'index'
  end

  # True when this action is one of TAILWIND_CRM_EXTRA_ACTIONS for this
  # controller or the converted controller it inherits from.
  def tailwind_crm_extra_action?
    self.class.ancestors.any? do |klass|
      klass.is_a?(Class) &&
        TAILWIND_CRM_EXTRA_ACTIONS.fetch(klass.name, []).include?(action_name)
    end
  end

  def tailwind_crm_excluded_action?
    self.class.ancestors.any? do |klass|
      klass.is_a?(Class) &&
        TAILWIND_CRM_EXCLUDED_ACTIONS.fetch(klass.name, []).include?(action_name)
    end
  end

  def pos_setting_sys_type
    @pos_setting&.sys_type || 'MunshiOnClick'
  end
 
  def set_pos_setting
    @pos_setting = PosSetting.first
    @pos_setting_sys_type = @pos_setting&.sys_type
    @pos_setting_sys_type_downcase = V2Route::Namespace.from(@pos_setting&.sys_type)

  end

  def check_system_type(pos_setting)
    
    pos_setting&.sys_type || 'MunshiOnClick'
  end

  def pos_setting_is_qr

    @pos_setting&.is_qr || false
  end

  def pos_setting_is_sms
    @pos_setting&.is_sms || false
  end

  def pos_setting_display_name
    @pos_setting&.display_name || 'MunshiOnClick'
  end

  def check_display_name(pos_setting)

    pos_setting&.brand_name.presence || 'MunshiOnClick'
  end

  # The name every tenant is seeded with; until a company renames itself it
  # is not a brand, and showing it in the browser tab looks like a bug.
  PLACEHOLDER_COMPANY_NAMES = ['New Company'].freeze
  DEFAULT_TAB_TITLE = 'MOC - CRM'

  # Browser-tab title only. PDFs and headers keep check_display_name, so a
  # company that never set a name still prints whatever it printed before.
  def tab_title(pos_setting)
    name = pos_setting&.brand_name.to_s.strip
    return DEFAULT_TAB_TITLE if name.blank? || PLACEHOLDER_COMPANY_NAMES.include?(name)

    name
  end

  def wicked_image_active_storage_workaround(image)

    if image.is_a? ActiveStorage::Attachment
      save_path = Rails.root.join('tmp', "#{image.id}.jpg")
      File.open(save_path, 'wb') do |file|
        file << image.blob.download
      end
      save_path.to_s
    end
  end

  def number_to_words(num)

    numbers_to_name = {
      10_000_000 => 'crore',
      100_000 => 'lakh',
      1000 => 'thousand',
      100 => 'hundred',
      90 => 'ninety',
      80 => 'eighty',
      70 => 'seventy',
      60 => 'sixty',
      50 => 'fifty',
      40 => 'forty',
      30 => 'thirty',
      20 => 'twenty',
      19 => 'nineteen',
      18 => 'eighteen',
      17 => 'seventeen',
      16 => 'sixteen',
      15 => 'fifteen',
      14 => 'fourteen',
      13 => 'thirteen',
      12 => 'twelve',
      11 => 'eleven',
      10 => 'ten',
      9 => 'nine',
      8 => 'eight',
      7 => 'seven',
      6 => 'six',
      5 => 'five',
      4 => 'four',
      3 => 'three',
      2 => 'two',
      1 => 'one'
    }

    log_floors_to_ten_powers = {
      0 => 1,
      1 => 10,
      2 => 100,
      3 => 1000,
      4 => 1000,
      5 => 100_000,
      6 => 100_000,
      7 => 10_000_000
    }

    num = num.to_i
    return '' if num <= 0 or num >= 100_000_000

    log_floor = Math.log(num, 10).floor
    ten_power = log_floors_to_ten_powers[log_floor]

    if num <= 20
      numbers_to_name[num]
    elsif log_floor == 1
      rem = num % 10
      [numbers_to_name[num - rem], number_to_words(rem)].join(' ')
    else
      [number_to_words(num / ten_power), numbers_to_name[ten_power], number_to_words(num % ten_power)].join(' ')
    end
  end

  def send_sms(to, msg, redirect_url, type)

    if type == 'urdu'
      send_sms_urdu(to, msg, redirect_url)
    else
      send_sms_english(to, msg, redirect_url)
    end
  end

  def send_sms_english(to, msg, _redirect_url)

    sms_templates = @pos_setting&.sms_templates.presence || {}
    msg = sms_templates['sms_header'].to_s + msg.to_s + sms_templates['sms_footer'].to_s
    if @pos_setting.is_sms.present? && to.present?
      sms_user = @pos_setting.sms_user
      sms_pass = @pos_setting.sms_pass
      sms_mask = @pos_setting.sms_mask
      msg = ERB::Util.url_encode(msg)
      sms_mask_erb = ERB::Util.url_encode(sms_mask)
      # request='http://my.ezeee.pk/sendsms_url.html?Username='+sms_user+'&Password='+sms_pass+'&From='+ERB::Util.url_encode(sms_mask)+'&To='+to+'&Message='+msg.to_s
      # response = HTTParty.get(request)
      SmsJob.perform_later(sms_user, sms_pass, sms_mask_erb, to, msg)
      SmsLog.create(sms_from: sms_mask, sms_to: to, msg: msg, sms_by: current_user&.user_name, response: response.body)
    end
  end

  def send_sms_urdu(to, msg, _redirect_url)
    sms_templates = @pos_setting&.sms_templates.presence || {}
    msg = sms_templates['sms_header'].to_s + msg.to_s + sms_templates['sms_footer'].to_s
    if @pos_setting.is_sms.present? && to.present?
      sms_user = @pos_setting.sms_user
      sms_pass = @pos_setting.sms_pass
      sms_mask = @pos_setting.sms_mask
      msg = ERB::Util.url_encode(msg)
      sms_mask_erb = ERB::Util.url_encode(sms_mask)
      SmsJob.perform_later(sms_user, sms_pass, sms_mask_erb, to, msg)
      SmsLog.create(sms_from: sms_mask, sms_to: to, msg: msg, sms_by: current_user&.user_name, response: response.body)
    end
  end

  # The Rails 7.1 fix for `layout: 'pdf.html'` (246 call sites) used to live
  # here as a `render` override that pinned every `render pdf:` to
  # formats: [:html]. That resolved the layout but also made actions with an
  # index.pdf.erb render their index.html.erb page as the PDF.
  # LegacyPdfRendering (included above) replaces it: the template keeps the
  # request's format and the layout is found by name in whichever format it
  # exists.

  def print_pdf(pdf_title, pdf_layout, page_size, html = false, orientation = 'Portrait')
    
    request.format = 'pdf'

    respond_to do |format|
      format.html
      format.pdf do
        render pdf: pdf_title,
               template: print_pdf_template,
               layout: pdf_layout,
               page_size: page_size,
               orientation: orientation,
               margin: {
                 margin_top: @pos_setting&.pdf_margin_top.to_f,
                 margin_right: @pos_setting&.pdf_margin_right.to_f,
                 margin_bottom: @pos_setting&.pdf_margin_bottom.to_f,
                 margin_left: @pos_setting&.pdf_margin_left.to_f
               },
               encoding: 'UTF-8',
               footer: {
                 right: '[page] of [topage]'
               },
               show_as_html: (params[:debug].present? || html)
      end
    end
  end

  # The template print_pdf renders. nil lets wicked_pdf name it from
  # controller_path and the action, which skips template inheritance; a
  # controller whose templates live under a parent's path says so here.
  def print_pdf_template
    nil
  end

  def print_barcode(pdf_title)

    request.format = 'pdf'
    respond_to do |format|
      format.html
      format.pdf do
        render pdf: pdf_title,
               page_height: '1.2in',
               page_width: '1.6in',
               encoding: 'UTF-8',
               show_as_html: (params[:debug].present? || false)
      end
    end
  end
  
  # Options for the profile menu's "Change Company Type" picker, as
  # [label, company_type] pairs — the same shape legacy built with
  #   eval(current_user.company_list.to_s).map { |p| [p.first, p.last] }
  #
  # Parsed rather than eval'd: company_list is a user-editable column rendered
  # on every request, and eval on it is arbitrary code execution. This accepts
  # the formats that column has actually held — a JSON array of pairs, the Ruby
  # literal legacy wrote, and a plain comma/newline list (where each entry is
  # its own label).
  helper_method :company_switch_options
  def company_switch_options
    @company_switch_options ||=
      company_list_entries.filter_map do |entry|
        pair = Array(entry).flatten.map { |value| value.to_s.strip }.reject(&:blank?)
        next if pair.empty?

        [pair.first, pair.last]
      end
  end

  def company_list_entries
    raw = current_user&.company_list
    case raw
    when Array  then raw
    when Hash   then raw.to_a
    when String then parse_company_list(raw)
    else []
    end
  end

  def parse_company_list(raw)
    text = raw.strip
    return [] if text.blank?

    begin
      parsed = JSON.parse(text)
      return parsed.is_a?(Hash) ? parsed.to_a : Array(parsed)
    rescue JSON::ParserError
      # Legacy stored a Ruby literal with single quotes, which JSON rejects.
      # Pull the quoted tokens out in pairs instead of eval'ing the column.
      tokens = text.scan(/['"]([^'"]+)['"]/).flatten
      return tokens.each_slice(2).to_a if tokens.any?

      text.split(/[,\r\n]+/)
    end
  end

  def set_company_type
    tenant = current_user&.superAdmin&.company_type.presence || current_user&.company_type.presence
    tenant ||= tenant_key_from_receivable(params[:receivable]) if params[:receivable].present?
    RequestStore.store[:company_type] = tenant if tenant.present?
    ApplicationRecord.set_connection

    @pos_setting = PosSetting.last
    @pos_setting_sys_type = @pos_setting.sys_type if @pos_setting.present?
    @pos_setting_sys_type_downcase = V2Route::Namespace.from(@pos_setting&.sys_type)
    @total_cash = @pos_setting&.cash_in_hand
    # The navbar's account figures and follow-up bell are read when the navbar
    # renders (navigation_counts), not here.
    @max_expenses = ExpenseEntry.where.not(max_amount: nil, max_credit: nil)
    @max_ledger_books = LedgerBook.where.not(max_credit: nil, max_debit: nil)
    @max_payments = Payment.where.not(max_credit: nil, max_debit: nil)
    pos_max_time = @pos_setting&.extra_settings&.try(:[], 'max_time_limit')
    if pos_max_time.present?
      @max_expenses.each do |expense|
        expense.destroy if expense.created_at < DateTime.now - pos_max_time.minutes
      end
      @max_ledger_books.each do |ledger_book|
        ledger_book.destroy if ledger_book.created_at < DateTime.now - pos_max_time.minutes
      end
      @max_payments.each do |payment|
        payment.destroy if payment.created_at < DateTime.now - pos_max_time.minutes
      end
    end

  end

  # Queues the CSV on Sidekiq (CsvExportJob) and sends the user back to the
  # page, as download_pdf_file below does for PDFs: the same poller and
  # Downloads tray fetch it when ready, and it is kept for the Reports tab.
  #
  # It used to be built in the request, reading every row (and a query per
  # row for columns like "customer.name") while a web worker waited -- the
  # 21,000-invoice sales list's CSV held one for the whole export.
  #
  # header: columns to use instead of the table's csv_templates row, as
  # { field => label } (see CsvExportService#initialize).
  # records: a relation to export instead of @q's result, for rows that are
  # not the list's own (a voucher list's lines). Already narrowed to the ticked
  # rows and preloaded: CsvExportService does neither to records it is given.
  def download_csv_file(table_name:, method_name:, controller_name:, header: nil, records: nil)
    return unless params[:csv].present?

    service = CsvExportService.new(
      table_name: table_name,
      method_name: method_name,
      query: @q,
      company_name: super_admin_company_name,
      controller_name: controller_name,
      controller: self,
      records: records,
      header: header
    )

    # The database this request is connected to, as for download_pdf_file.
    tenant = Thread.current[:ar_connection_key] || Rails.env
    token = SecureRandom.urlsafe_base64(18)
    payload = service.job_payload(user: current_user, tenant: tenant)
    ExportStore.write_job(token, payload)
    ExportStore.write_meta(token, company: super_admin_company_name, user_id: current_user.id,
                                  attrs: payload.slice('title').merge('format' => 'csv'))
    CsvExportJob.perform_later(token)

    export_queued(token, format: 'csv',
                         notice: 'Your CSV is being prepared. It will download automatically when it is ready.')
  rescue ExportRowLimit::Exceeded => e
    export_refused(e.message)
  end

  # How a queued export answers. Asked for as JSON -- crm_scaffold.js's
  # in-place exports (data-crm-export-in-place: the users' and staff's
  # Payables / Receivables panes, which the redirect back reopened on All
  # records with their filters gone) -- it is the token, which the page hands
  # to the navbar's Downloads tray. Otherwise back to the page, with the token
  # in the flash for _export_poller.
  def export_queued(token, format:, notice:)
    return render(json: { token: token, format: format, notice: notice }) if request.format.json?

    flash[:export_token] = token
    flash[:export_format] = format if format == 'csv'
    redirect_back fallback_location: root_path, notice: notice
  end

  def export_refused(message)
    return render(json: { error: message }, status: :unprocessable_entity) if request.format.json?

    redirect_back fallback_location: root_path, alert: message
  end

  # Queues the PDF on Sidekiq (PdfExportJob) and sends the user back to the page
  # they clicked from. The export token goes along in the flash; the page polls
  # ExportsController#status with it and downloads the file once it is ready
  # (layouts/shared/_export_poller). The file is kept in ExportStore for a week,
  # listed in the module's Reports tab.
  #
  # Rendering in the request tied up a web worker for as long as wkhtmltopdf
  # ran -- several seconds for a long list -- and before that it only wrote the
  # file and redirected, so nothing downloaded at all.
  #
  # template: ERB source to render instead of the pdf_templates row's content
  # (its page settings still apply).
  def download_pdf_file(table_name:, method_name:, controller_name:, template: nil)
    return unless params[:pdf].present?

    # A single-record ("show") template reads data.first and has nothing to
    # draw without one: a deleted or mistyped id raised inside the template and
    # 500'd. Say so instead.
    if method_name.to_s == 'show' && @q.respond_to?(:result) && !@q.result.exists?
      export_refused('That record could not be found, so there is nothing to export.')
      return
    end

    service = PdfExportService.new(
      controller: self,
      table_name: table_name,
      method_name: method_name,
      query: @q,
      company_type: super_admin_company_name,
      controller_name: controller_name,
      template: template
    )

    # The database this request is actually connected to (set by
    # ApplicationRecord.set_connection), so the job reads the same tenant the
    # user was looking at.
    tenant = Thread.current[:ar_connection_key] || Rails.env
    token = SecureRandom.urlsafe_base64(18)
    payload = service.job_payload(user: current_user, tenant: tenant)
    # Rendered to HTML here, so the job needs no database and runs without
    # waiting on ActiveJobTenantLock (PdfExportService.html_job). A list too
    # long to read in the request goes as its query instead, and the job
    # reads and renders it (PdfExportService#deferred?).
    job = service.deferred? ? payload : PdfExportService.html_job(payload)
    ExportStore.write_job(token, with_whatsapp_delivery(job, token))
    # For the navbar's Downloads list (export_tray_items). A PDF going to
    # WhatsApp is not a download.
    unless whatsapp_pdf_delivery
      ExportStore.write_meta(token, company: super_admin_company_name, user_id: current_user.id,
                                    attrs: payload.slice('title', 'count', 'filename'))
    end
    PdfExportJob.perform_later(token)
    return render_whatsapp_delivery_queued if whatsapp_pdf_delivery

    notice = 'Your PDF is being prepared. It will download automatically when it is ready.'
    if service.deferred?
      notice = "This list has #{ActiveSupport::NumberHelper.number_to_delimited(payload['count'])} rows, so your PDF " \
               'may take a minute or two. It will download automatically when it is ready.'
    end
    export_queued(token, format: 'pdf', notice: notice)
  rescue ExportRowLimit::Exceeded => e
    export_refused(e.message)
  end

  def delete_image_attachment

    @image = ActiveStorage::Blob.find_signed(params[:id])
    @image.attachments.first.purge_later
    redirect_back(fallback_location: request.referer)
  end

  def check_can_create(temp_module)
    temp_module.can_create
  end

  def check_can_read(temp_module)
    temp_module.can_read
  end

  def check_can_update(temp_module)
    temp_module.can_update
  end

  def check_can_delete(temp_module)
    temp_module.can_delete
  end

  def check_can_download_csv(temp_module)
    temp_module&.can_download_csv
  end

  def check_can_download_pdf(temp_module)
    temp_module&.can_download_pdf
  end

  def check_can_accessed(temp_module)
    !temp_module.can_accessed
  end

  def check_is_hidden(temp_module)
    temp_module.is_hidden
  end

  def check_can_import_export(temp_module)
    temp_module.can_import_export
  end

  def check_can_send_email(temp_module)
    temp_module.can_send_email
  end

  def default_accees

    # All Permission of Current User
    if current_user.present?
      @all_permissions = User.eager_load(:user_permissions).find(current_user&.id).user_permissions
      grant_restaurant_permission
      # Same value as user_permissions.maximum(:updated_at) for fragment-cache
      # keys (sidebar, quick menu, dashboard module search) without a second query.
      @user_permissions_cache_version = @all_permissions.map { |perm| perm.updated_at&.to_i }.max
    end
  end

  # A FastFood company runs the restaurant screens, but users created before
  # the restaurant module existed have no row for it, so the menu hid it and
  # the pages refused them. They get that one row, with their role's defaults,
  # when they first open a FastFood company. A row that exists is left as it is.
  def grant_restaurant_permission
    return unless @pos_setting&.sys_type == 'FastFood'
    return if @all_permissions.any? { |perm| perm.module == 'restaurant' }

    flags = current_user.default_permission_flags or return
    @all_permissions.create(flags.merge(module: 'restaurant', is_hidden: false))
  end

  def check_access

    # Some controllers skip authenticate_user! for :index (ProductsController does),
    # so this callback can run with nobody signed in. default_accees only assigns
    # @all_permissions when current_user is present, so `.select` below was called
    # on nil - and because Kernel#select is private, that surfaced as the confusing
    # "private method `select' called for nil:NilClass". Predates the Rails 7.1
    # upgrade. There is nothing to authorise without a user, so ask for sign-in.
    return authenticate_user! if current_user.blank? || @all_permissions.nil?

    # Current User Current Module Permission
    # Both sides of the order screens share the one Orders permission; both
    # warranty pages and the serial stock-take the Product warranties one; the
    # Raw Material Stock Log is the Stock Logs page for raw items; and Chart of
    # Account / Journal / TB / P&L / Balance Sheet / Cash Flow share the one
    # chart_of_accounts row the menu already checks (keepr_* was never a
    # permission module); Contract Types sit under Contract in the menu and
    # share the contracts row (old users often have no contract_types row);
    # CRM Notes is listed under CRM (crms) but the page is notes.
    permission_module = if %w[order_sales order_purchases sale_orders purchase_orders].include?(controller_name)
                          "orders"
                        elsif %w[purchase_warranties sale_warranties serial_adjustments].include?(controller_name)
                          "product_warranties"
                        elsif controller_name == "stock_logs"
                          "product_stock_logs"
                        # Salary Calculation worksheet shares the Salaries (debit)
                        # permission: there is no separate module row for it.
                        elsif controller_name == "salary_calculations"
                          "salaries"
                        elsif controller_path.start_with?("restaurant/")
                          "restaurant"
                        elsif %w[keepr_accounts keepr_journals].include?(controller_name)
                          "chart_of_accounts"
                        elsif controller_name == "contract_types"
                          "contracts"
                        elsif controller_name == "notes"
                          "crms"
                        elsif controller_path == 'taxi/purchase_sale_items'
                          'purchase_sale_details'
                        else
                          controller_name
                        end
    @module_permission = module_permission_for(permission_module)

    # A user with no permission row for this module previously reached
    # check_is_hidden(nil) and raised NoMethodError. Treat a missing row the same
    # way an is_hidden row is treated: the module is not available to them.
    if @module_permission.nil?
      respond_to do |format|
        format.html { redirect_to dashboard_path, alert: 'Your system does not have this module' }
      end
      return
    end

    if check_is_hidden(@module_permission) # False
      respond_to do |format|
        format.html do
          redirect_to dashboard_path, alert: 'Your system does not have this module'
        end
      end
    elsif check_can_accessed(@module_permission) # True
      respond_to { |format| format.html { redirect_to dashboard_path, alert: 'You are not authorized.' } }
    end
  end

  # Legacy taxi screens (Kashaff, Maintenance) never ran check_access; v2 listings
  # use the same open access when the user has no permission row yet.
  OPEN_MODULE_PERMISSION = Struct.new(
    :id, :can_create, :can_update, :can_read, :can_delete, :can_accessed,
    :is_hidden, :can_download_pdf, :can_download_csv, :can_send_email, :can_import_export
  ).new(nil, true, true, true, true, true, false, true, true, true, true).freeze

  def check_access_allow_missing_module(permission_module = controller_name)
    return authenticate_user! if current_user.blank? || @all_permissions.nil?

    @module_permission = module_permission_for(permission_module) || OPEN_MODULE_PERMISSION

    if check_is_hidden(@module_permission)
      respond_to do |format|
        format.html { redirect_to dashboard_path, alert: 'Your system does not have this module' }
      end
    elsif check_can_accessed(@module_permission)
      respond_to { |format| format.html { redirect_to dashboard_path, alert: 'You are not authorized.' } }
    end
  end

  PERMISSION_COLUMNS = %i[id can_create can_update can_read can_delete can_accessed is_hidden can_download_pdf
                          can_download_csv can_send_email can_import_export].freeze

  # The current user's permission for a module. A user can hold several rows
  # for one module (copies older code created), and the users screen saves
  # each copy on its own; the one edited last is the one meant, and the one
  # rake user_permissions:dedupe keeps. A bare find_by took whichever copy the
  # database returned first -- often an old hidden one, so the page refused
  # a module the menu still offered.
  def module_permission_for(name)
    @all_permissions.select(*PERMISSION_COLUMNS).order(updated_at: :desc, id: :desc).find_by(module: name)
  end

  # Taxi exposed these without a Users → Permissions row; treat no row as visible.
  MENU_VISIBLE_WITHOUT_PERMISSION_ROW = %w[remarks maintenances].freeze

  def check_is_hidden_by_module(temp_module)

    return unless current_user.present?
    # The module's menu entries show when the permission the page will check
    # (module_permission_for) is not hidden -- not when any one copy is not,
    # which put links on the menu that the page then refused.
    latest = @all_permissions.select { |perm| perm.module == temp_module }
                             .max_by { |perm| [perm.updated_at || Time.at(0), perm.id] }
    return true if latest.nil? && MENU_VISIBLE_WITHOUT_PERMISSION_ROW.include?(temp_module)

    latest.present? && latest.is_hidden == false
  end

  # The bell's "Mark all as read": everything its unread badge counts for this
  # user. It used to take ids from the browser, which let anyone mark anyone's.
  def read_all
    follow_up_notification_scope.where(is_read: false).update_all(is_read: true, updated_at: Time.current)
    respond_to do |format|
      format.html { redirect_back fallback_location: root_path, status: :see_other }
      format.json { render json: { success: 'Data updated successfully' } }
    end
  end

  def read_follow_up

    follow_up = FollowUp.find(params[:follow_up_id])
    follow_up.update(is_read: true)
    type = follow_up&.followable_type
    case type
    when 'SysUser'
      redirect_to crm_path(follow_up.followable.id)
    when 'Order', 'SaleOrder'
      redirect_to helpers.orders_list_path(sale: true)
    when 'PurchaseOrder'
      redirect_to helpers.orders_list_path(sale: false)
    when 'ExpenseVoucher'
      redirect_to expense_vouchers_path
    when 'Sale', 'Purchase', 'SaleReturn', 'PurchaseReturn'
      redirect_to helpers.voucher_record_path(follow_up.followable)
    when 'PurchaseSaleDetail'
      if pos_setting_sys_type == 'Taxi'
        if follow_up.followable.transaction_type == 'Sale'
          redirect_to helpers.taxi_sale_invoices_index_path
        else
          redirect_to taxi_purchase_sale_details_path
        end
      else
        redirect_to purchase_sale_details_path
      end
    else
      redirect_to purchase_sale_details_path
    end
  end

  def check_subscription
    return unless current_user.present?

    # Enforced in every environment (incl. development) so deactivation actually
    # blocks. Each blocked case has its own page: monthly plan vs legacy yearly.
    # The rule itself is SubscriptionGate, shared with the QR sign-in claim,
    # which has to refuse before it creates a session rather than after.
    case SubscriptionGate.block_reason(current_user, @pos_setting)
    when :monthly
      reset_session
      redirect_to monthly_subscription_path
    when :yearly
      reset_session
      redirect_to subscription_path
    end
  end

  def coerce_json_params!(permitted, *keys)
    keys.each do |key|
      raw = permitted[key]
      next unless raw.is_a?(String)

      if raw.strip.empty?
        permitted[key] = nil
        next
      end

      parsed = begin
        JSON.parse(raw)
      rescue JSON::ParserError
        nil
      end
      permitted[key] = parsed if parsed.is_a?(Hash) || parsed.is_a?(Array)
    end

    permitted
  end

  private

  # Shared invoice links pass ?receivable= as either the tenant key (taxi) or
  # PosSetting#company_mask (uts). Only the tenant key is a database.yml suffix.
  def tenant_key_from_receivable(raw)
    key = raw.to_s.strip
    return if key.blank?
    return key if TenantRegistry.registered?(key)

    prefix = "#{Rails.env}_"
    CrmToLeadsMigration::ConnectionSwitcher.database_env_names.each do |env_name|
      next unless env_name.start_with?(prefix)

      company = env_name.delete_prefix(prefix)
      matched = false
      begin
        CrmToLeadsMigration::ConnectionSwitcher.with_env(env_name) do
          matched = PosSetting.where('LOWER(company_mask) = ?', key.downcase).exists?
        end
      rescue StandardError
        matched = false
      end
      return company if matched
    end

    nil
  end

  # NAVBAR_FOLLOW_UPS: how many follow-ups the bell's popover lists.
  NAVBAR_FOLLOW_UPS = 12

  # What layouts/shared/_navigation_bar shows besides the settings it gets from
  # set_company_type, read as the navbar renders, once per request:
  #   { account_balance: { title => amount }, account_amount_total:,
  #     follow_up_unread_count:, follow_ups: [the bell's latest] }
  #
  # These were read in set_company_type, a before_action, on every request --
  # the CRM's once-a-minute heartbeat, JSON lookups and redirects included,
  # none of which show a navbar. And the bell loaded every follow-up the user
  # can see, with each one's lead, to list 12. A controller that sets
  # @account_balance / @account_amount_total itself (CashInHandMethod,
  # reports) keeps its own figures. A Hash, not instance variables: the view
  # copied the controller's when rendering began, so ones set now would not
  # reach it.
  def navigation_counts
    @navigation_counts ||= begin
      balance = @account_balance
      total = @account_amount_total
      if balance.nil? || total.nil?
        account_ids = current_user&.extra_settings.try(:[], 'account_ids')
        accounts = account_ids.present? ? Account.where(id: account_ids) : Account.all
        balance ||= accounts.group(:title).sum(:amount)
        total ||= accounts.sum(:amount)
      end
      follow_ups = follow_up_notification_scope.preload(:followable).order(id: :desc).limit(NAVBAR_FOLLOW_UPS)
      if @pos_setting&.extra_settings.try(:[], 'only_crm_followups').present?
        follow_ups = follow_ups.where(reminder_type: [nil, 'crms'])
      end
      { account_balance: balance, account_amount_total: total,
        follow_up_unread_count: follow_up_notification_scope.where(is_read: false).count,
        follow_ups: follow_ups.to_a }
    end
  end

  # The follow-ups the navbar bell counts: everyone's for a user with
  # all_followups, otherwise only the ones assigned to them.
  def follow_up_notification_scope
    return FollowUp.all if current_user&.extra_settings.try(:[], 'all_followups') == true

    FollowUp.where(assigned_to_id: current_user&.id)
  end

  def set_current_user
    Current.user = current_user
    # Which screen made any stock change during this request (ProductStockLog).
    Current.request_origin = "#{controller_path}##{action_name}"
    Current.request_origin_id = params[:id].presence&.to_s
  end
end
