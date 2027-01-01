module ApplicationHelper
  # "Party ⟶ Lot ⟶ Room": the parts of a related record's label joined by an
  # arrow, blanks dropped (pickers and filters on the cold-storage forms).
  def arrow_label(*parts)
    parts.map { |part| part.to_s.strip }.reject(&:blank?).join(" \u{27F6} ")
  end

  # The @font-face src for a font in app/assets/fonts inside a PDF layout.
  #
  # The layouts embedded the Urdu font with wicked_pdf_asset_base64: 13MB of
  # TTF became 17.7MB of base64 inside EVERY PDF's HTML for multi-language
  # companies -- encoded in the request, stored with the job, and parsed by
  # wkhtmltopdf (5.0s and 435MB for a one-page document, against 0.84s and
  # 137MB loading the file). wkhtmltopdf runs on the same machine with
  # enable_local_file_access (config/initializers/wicked_pdf.rb), so it reads
  # the file directly. Same output, byte for byte.
  # Pages that count toward the Team Performance tab's "CRM time": the CRM
  # sidebar group's own pages (leads, follow-ups, CRM summary, ...).
  CRM_TIME_PATHS = %r{\A/(?:v2/[a-z]+/)?(?:leads|follow_ups|crm_summary|crm-summary|team_members|call_logs|
                     deal_types|task_types|lead_statuses|lead_sources|lead_projects|client_statuses|pools|
                     crms|user-performance|dangerous-zone|automations)(?:/|\z)}x.freeze

  def crm_time_tracked_page?
    return false unless user_signed_in? && request.format.html?
    return false if params[:pdf].present? || params[:csv].present?

    request.path.match?(CRM_TIME_PATHS)
  end

  def pdf_font_src(name)
    path = Rails.root.join('app/assets/fonts', File.basename(name))
    File.file?(path) ? "file://#{path}" : wicked_pdf_asset_base64(name)
  end
  # Options for the user form's Role select: [[label, roles_mask], ...].
  #
  # Built from User.valid_roles -- RoleModel's own list, which is what
  # authorization actually tests (`has_role?`), so the dropdown cannot drift from
  # the roles that exist.
  #
  # The forms used to pick between two column-less enums: User.user_roles, which
  # omits :developer, and User.dealer_roles for a "Dealer" tenant, which is three
  # COSMETIC relabels of the same masks (adminrole=4=admin, managerrole=8=staff,
  # agentrole=16=salesman) and silently drops super_admin, editor, visitor,
  # team_member and system_operator -- so on a Dealer tenant most roles could not
  # be assigned at all, and the three that could were under invented names.
  #
  # What the list contains depends on WHO is assigning, so nobody can grant a
  # role above their own standing:
  #
  #   developer        -> every role except developer itself.
  #   system_operator  -> the same.
  #   super_admin      -> the tenant tiers plus system_operator, but NOT
  #                       super_admin (one owner per tenant -- it is the account
  #                       that creates everyone else, see the "Created by"
  #                       picker).
  #   anyone else      -> the admin tier and below.
  #
  # :developer is never offered to anyone. It is the platform-staff account and
  # is not something a tenant's user form hands out; the existing developer
  # logins are seeded, and an edit keeps the mask it already has (see
  # V2::Zerobase::UsersController#reject_unassignable_role, which leaves a posted
  # mask alone when it matches the record's current one).
  #
  # Only the first three can reach the form at all (see
  # V2::Zerobase::UsersController#require_user_manager); the last line is the
  # floor, not an expectation.
  ADMIN_TIER_ROLES = %i[admin staff salesman editor visitor team_member].freeze

  def assignable_roles_for(user = current_user)
    return User.valid_roles - %i[developer] if user&.developer? || user&.system_operator?
    return User.valid_roles - %i[developer super_admin] if user&.super_admin?

    ADMIN_TIER_ROLES
  end

  def user_role_options(user = current_user)
    # & preserves User.valid_roles' declaration order, so the list reads
    # developer -> system_operator regardless of how the sets are written.
    (User.valid_roles & assignable_roles_for(user)).map do |role|
      [role.to_s.tr("_", " ").split.map(&:capitalize).join(" "), User.mask_for(role)]
    end
  end

  # Human label for a user's role, for the navbar profile chip.
  #
  # `roles` is RoleModel's set of symbols, which is EMPTY when roles_mask is nil
  # (a real state here -- see the accounts with no mask), so this must not assume
  # a first element. A user normally holds exactly one role; if several are set
  # they are all listed rather than silently showing the first.
  def user_role_label(user = current_user)
    names = Array(user&.roles).map { |r| r.to_s.tr("_", " ").split.map(&:capitalize).join(" ") }
    names.presence&.join(", ")
  end

  # Base paths for dashboard calendar Transaction Summary quick actions (date appended client-side as transaction_date).
  def dashboard_calendar_quick_sale_url
    v2_route("new_v2_#{dashboard_calendar_namespace}_sales_invoice_path", product: true)
  end

  def dashboard_calendar_quick_purchase_url
    v2_route("new_v2_#{dashboard_calendar_namespace}_purchase_path", product: true)
  end

  def dashboard_calendar_quick_expense_url
    down = controller&.instance_variable_get(:@pos_setting_sys_type_downcase).presence || pos_setting_sys_type.to_s.downcase
    down.present? ? v2_route("new_v2_#{down}_expense_path") : new_expense_entry_path
  end

  def dashboard_calendar_quick_salary_url
    new_salary_path
  end

  def dashboard_calendar_quick_payment_debit_url
    new_payment_path(jama: true)
  end

  def dashboard_calendar_quick_payment_credit_url
    new_payment_path
  end

  def dashboard_calendar_quick_ledger_url
    new_ledger_book_path
  end

  def dashboard_calendar_quick_staff_ledger_url
    new_staff_ledger_book_path
  end

  # Base index paths for dashboard calendar Transaction Summary view (eye) actions.
  # Date range q[created_at_gteq/lteq] appended client-side.

  def dashboard_calendar_date_range_params(date_key)
    { 'q[created_at_gteq]' => date_key, 'q[created_at_lteq]' => date_key }
  end

  def dashboard_calendar_list_sale_url
    v2_route("v2_#{dashboard_calendar_namespace}_sales_invoices_path")
  end

  def dashboard_calendar_list_purchase_url
    v2_route("v2_#{dashboard_calendar_namespace}_purchases_path")
  end

  # The tenant's v2 route namespace (the sys_type downcased).
  def dashboard_calendar_namespace
    controller&.instance_variable_get(:@pos_setting_sys_type_downcase).presence || pos_setting_sys_type.to_s.downcase
  end

  def dashboard_calendar_list_expense_url
    down = controller&.instance_variable_get(:@pos_setting_sys_type_downcase).presence || pos_setting_sys_type.to_s.downcase
    down.present? ? v2_route("v2_#{down}_expenses_path") : expenses_path
  end

  def dashboard_calendar_list_salary_url
    salaries_path
  end

  def dashboard_calendar_list_ledger_url
    ledger_books_path
  end

  def dashboard_calendar_list_staff_ledger_url
    staff_ledger_books_path
  end

  # A table figure at a fixed 2dp.
  #
  # number_with_delimiter prints whatever precision the value happens to carry,
  # so a column could read "0.0" on one row and "15,760,035.06" on the next —
  # the decimal points did not line up and the column could not be scanned.
  def crm_amount(value, precision: 2)
    number_with_precision(value.to_f, precision: precision, delimiter: ',')
  end

  # A value for an <input type="date">, which accepts ONLY "YYYY-MM-DD".
  #
  # The reports controllers hold these bounds as Time/DateTime — @end_date is
  # `Date.today.end_of_day` and sale_report's pair are `DateTime.now` — so the
  # field received "2026-09-10 23:59:59 +0500" or a full ISO8601 timestamp. The
  # browser silently REJECTS a value it cannot parse and renders the input
  # blank, so the filter looked unset while the controller was in fact
  # filtering on it. Formatting here rather than in the controller, because
  # those same values feed the Ransack query and the PDF branch.
  #
  # A string already in YYYY-MM-DD form (what the form posts back) is kept as
  # is; anything unparseable becomes "" rather than raising.
  def crm_date_value(value)
    return "" if value.blank?
    return value if value.is_a?(String) && value.match?(/\A\d{4}-\d{2}-\d{2}\z/)

    (value.respond_to?(:strftime) ? value : Time.zone.parse(value.to_s))
      &.strftime("%Y-%m-%d").to_s
  rescue ArgumentError, TypeError
    ""
  end

  # "urdu-font" only when the text actually contains Arabic-script characters.
  #
  # The class is `font-size: 20px !important` with a Nastaliq face — correct for
  # Urdu, which is unreadable at body size, and wrong for everything else. It was
  # applied unconditionally to whole columns, so Latin titles rendered at 20px
  # too: "Company Cash" wrapped onto two lines and pushed table rows to ~80px.
  #
  # Applying it per value keeps Urdu legible without letting it set the size of
  # rows that have none.
  def urdu_class(text)
    "urdu-font" if text.to_s.match?(/[؀-ۿݐ-ݿﭐ-﷿ﹰ-﻿]/)
  end

  def rescued_csrf_meta_tags
    csrf_meta_tags
  rescue ArgumentError
    request.reset_session
    csrf_meta_tags
  end

  # Client domains pointed at this server whose sign-in page shows their own
  # logo instead of the MOC brand panel (devise/sessions/new). Keyed on the
  # bare host, so http/https and any port match.
  SIGN_IN_BRANDS = {
    'crm.dayimdevelopers.com' => { name: 'Dayim Developers', logo: 'dayim-developers-logo.png' }
  }.freeze

  def sign_in_brand
    SIGN_IN_BRANDS[request.host]
  end

  def self.asset_data_base64(path)
    asset = Rails.application.assets.find_asset(path)
    throw "Could not find asset '#{path}'" if asset.nil?
    base64 = Base64.encode64(asset.to_s).gsub(/\s+/, "")
    "data:#{asset.content_type};base64,#{Rack::Utils.escape(base64)}"
  end
  def format_sales_amount(amount)
    case amount
    when 0...1_000
      amount.to_s
    when 1_000...1_00_000
      "#{(amount / 1_000).round(2)}K"
    when 1_00_000...1_00_00_000
      "#{(amount / 1_00_000).round(2)}L"
    else
      "#{(amount / 1_00_00_000).round(2)}Cr"
    end
  end

  # V2 CRM sidebar: index uses Ransack q[assigned_to_id_in] (search) and d[assigned_to_id_in] (archived).
  def v2_crm_on_leads_index_path?
    return false if @pos_setting_sys_type_downcase.blank?

    request.path.start_with?(v2_route("v2_#{@pos_setting_sys_type_downcase}_leads_path"))
  end

  def v2_crm_my_leads_filter_active?
    return false if @pos_setting_sys_type_downcase.blank?

    mine = [current_user.id]
    q_ids = Array(params.dig(:q, :assigned_to_id_in)).map(&:to_i).reject(&:zero?).uniq
    d_ids = Array(params.dig(:d, :assigned_to_id_in)).map(&:to_i).reject(&:zero?).uniq
    q_ids == mine || d_ids == mine
  end

  def v2_crm_leads_list_active?
    v2_crm_on_leads_index_path? && !v2_crm_my_leads_filter_active?
  end

  def v2_crm_my_leads_menu_active?
    v2_crm_on_leads_index_path? && v2_crm_my_leads_filter_active?
  end

  def v2_route_namespace
    down = @pos_setting_sys_type_downcase.presence ||
           controller&.instance_variable_get(:@pos_setting_sys_type_downcase).presence
    ps = pos_setting_record

    resolved = V2Route::Namespace.from(down).presence ||
               V2Route::Namespace.from(ps&.sys_type).presence
    return resolved if resolved.present?

    registered_v2_route_namespace
  end

  # When sys_type is unset, use whichever v2 module this install actually routes (e.g. taxi-only).
  def registered_v2_route_namespace
    %w[taxi pos housingscheme mobileshop industry batamega].find do |ns|
      respond_to?(:"v2_#{ns}_products_path") || respond_to?(:"v2_#{ns}_sales_path")
    end
  end

  # Legacy v1 screens under /:namespace/<resource> (products, sys_users, …).
  def tenant_route_namespace(resource_segment)
    candidates = [
      v2_route_namespace,
      V2Route::Namespace.from(pos_setting_record&.sys_type),
      'taxi',
      'pos'
    ].filter_map { |ns| ns.to_s.presence }.uniq

    candidates.find { |ns| respond_to?(:"#{ns}_#{resource_segment}_path") } || candidates.first || 'pos'
  end

  def tenant_products_path(**options)
    public_send(:"#{tenant_route_namespace('products')}_products_path", **options)
  end

  def tenant_purchase_sale_details_path(**options)
    ns = tenant_route_namespace('purchase_sale_details')
    public_send(:"#{ns}_purchase_sale_details_path", **options)
  end

  # Taxi "Sales → List" (Sale of the Day book) at /purchase_sale_details?sale=true.
  def taxi_sale_invoices_index_path(options = {}, **kwargs)
    options = options.to_h.merge(kwargs)
    flattened_purchase_sale_details_path({ sale: true }.merge(options))
  end

  # Taxi ride-level sale book at /purchase_sale_items?sale=true (one row per route).
  def taxi_sale_routes_index_path(options = {}, **kwargs)
    options = options.to_h.merge(kwargs)
    flattened_purchase_sale_items_path({ sale: true }.merge(options))
  end

  # Collection list links only — POST/create and member routes stay on /taxi/...
  def taxi_purchase_sale_details_path(options = {}, **kwargs)
    options = options.to_h.merge(kwargs)
    if taxi_psd_flat_index_link?(options)
      return flattened_purchase_sale_details_path(options)
    end

    Rails.application.routes.url_helpers.taxi_purchase_sale_details_path(options)
  end

  # Sales → Add Invoice (legacy PurchaseSaleDetail#new for taxi).
  def new_taxi_sale_invoice_path(options = {}, **kwargs)
    options = options.to_h.merge(kwargs)
    new_flattened_purchase_sale_detail_path({ transaction_type: :sale, product: true }.merge(options))
  end

  def taxi_psd_flat_index_link?(options)
    options = options.stringify_keys
    return false if options['id'].present?

    options['sale'].present?
  end
  private :taxi_psd_flat_index_link?

  def tenant_sys_users_collection_path(action, **options)
    ns = tenant_route_namespace('sys_users')
    public_send(:"#{action}_#{ns}_sys_users_path", **options)
  end

  # PosSetting for links (sidebar may render before @pos_setting is assigned).
  def pos_setting_record
    @pos_setting ||
      controller&.instance_variable_get(:@pos_setting) ||
      PosSetting.first
  end

  # Wrap PDF body so POS footer sits at the bottom of the section's last page (unpatched wkhtml).
  def pos_branding_pdf_section(&block)
    ps = pos_setting_record
    body = capture(&block)
    return body unless PosBrandingWickedPdf.render_footer_in_body?(ps)

    footer_px = PosBrandingWickedPdf.footer_branding_height_px(ps)
    render partial: 'layouts/pos_branding_pdf_section',
           formats: [:html],
           locals: { content: body, footer_px: footer_px }
  end

  def pos_branding_pdf_root_html_class
    return unless PosBrandingWickedPdf.render_footer_in_body?(pos_setting_record)

    'pos-branding-pdf-root'
  end

  def edit_pos_setting_nav_path(**options)
    ps = pos_setting_record
    return if ps.blank?

    edit_pos_setting_path(ps, **options)
  end

  def v2_namespaced_sales_path(**options)
    # Flattened: /sales is canonical.

    d = v2_route_namespace
    return '#' if d.blank?

    v2_route("v2_#{d}_sales_path", **options)
  end

  # Who may reassign a lead or change its status from the listing row.
  #
  # The row used to test `admin? || super_admin? || staff?` inline, which left
  # :developer out — so a developer saw a read-only "—" in the Agent column
  # while get_leads_scope_for_role (leads_dashboard_stats.rb) already grants
  # developers the SAME full Lead.all scope as an admin. The two disagreed about
  # the same person. Named here so the row, the bulk dialog and the toolbar all
  # ask one question.
  def can_edit_lead_assignment?
    return false unless current_user

    current_user.admin? || current_user.super_admin? ||
      current_user.staff? || current_user.developer?
  end

  # CRM Summary needs no v2_namespaced_* wrapper: it is a single flat route at
  # /crm-summary, not generated per business type, so views and controllers
  # call crm_summary_analytics_path / _reports_path / _dashboard_path etc.
  # directly.

  def v2_namespaced_crm_summary_index_path(**options)
    d = @pos_setting_sys_type_downcase
    return '#' if d.blank?

    send(:"v2_#{d}_crm_summary_index_path", **options)
  end

  def v2_namespaced_crm_summary_dashboard_path(**options)
    d = @pos_setting_sys_type_downcase
    return '#' if d.blank?

    send(:"dashboard_v2_#{d}_crm_summary_index_path", **options)
  end

  def v2_namespaced_crm_summary_calendar_month_path(**options)
    d = @pos_setting_sys_type_downcase
    return '#' if d.blank?

    send(:"calendar_month_v2_#{d}_crm_summary_index_path", **options)
  end

  def v2_namespaced_crm_summary_comparison_path(**options)
    d = @pos_setting_sys_type_downcase
    return '#' if d.blank?

    send(:"comparison_v2_#{d}_crm_summary_index_path", **options)
  end

  def v2_namespaced_crm_summary_today_followups_path(**options)
    d = @pos_setting_sys_type_downcase
    return '#' if d.blank?

    send(:"today_followups_v2_#{d}_crm_summary_index_path", **options)
  end

  def v2_namespaced_sales_dashboard_path(**options)
    d = @pos_setting_sys_type_downcase
    return '#' if d.blank?

    v2_route("dashboard_v2_#{d}_sales_path", **options)
  end

  # Orders tab payload on the Sales Summary screen (Order/OrderItem rather than
  # the sales tree). Collection routes prefix the action, so the helper is
  # orders_dashboard_v2_<module>_sales_path.
  def v2_namespaced_sales_orders_dashboard_path(**options)
    d = @pos_setting_sys_type_downcase
    return '#' if d.blank?

    v2_route("orders_dashboard_v2_#{d}_sales_path", **options)
  end

  def v2_namespaced_sales_calendar_month_path(**options)
    d = @pos_setting_sys_type_downcase
    return '#' if d.blank?

    v2_route("calendar_month_v2_#{d}_sales_path", **options)
  end

  def v2_namespaced_purchase_summaries_path(**options)
    # Flattened: /purchase_summaries is canonical.

    d = @pos_setting_sys_type_downcase
    return '#' if d.blank?

    v2_route("v2_#{d}_purchase_summaries_path", **options)
  end

  def v2_namespaced_purchase_dashboard_path(**options)
    d = @pos_setting_sys_type_downcase
    return '#' if d.blank?

    v2_route("dashboard_v2_#{d}_purchase_summaries_path", **options)
  end

  def v2_namespaced_purchase_calendar_month_path(**options)
    d = @pos_setting_sys_type_downcase
    return '#' if d.blank?

    v2_route("calendar_month_v2_#{d}_purchase_summaries_path", **options)
  end

  def v2_namespaced_expense_summaries_path(**options)
    # Flattened: /expense_summaries is canonical, so emit it rather than the
    # namespaced URL that would only 301 back here.

    d = @pos_setting_sys_type_downcase
    return '#' if d.blank?

    v2_route("v2_#{d}_expense_summaries_path", **options)
  end

  # The voucher-side summary. Its bill-side counterpart is
  # v2_namespaced_expense_summaries_path above.
  def v2_namespaced_expense_voucher_summaries_path(**options)
    # Flattened: /expense_voucher_summaries is canonical, so emit it rather than the
    # namespaced URL that would only 301 back here.

    d = @pos_setting_sys_type_downcase
    return '#' if d.blank?

    v2_route("v2_#{d}_expense_voucher_summaries_path", **options)
  end

  def v2_namespaced_expense_dashboard_path(**options)
    d = @pos_setting_sys_type_downcase
    return '#' if d.blank?

    v2_route("dashboard_v2_#{d}_expense_summaries_path", **options)
  end

  def v2_namespaced_expense_calendar_month_path(**options)
    d = @pos_setting_sys_type_downcase
    return '#' if d.blank?

    v2_route("calendar_month_v2_#{d}_expense_summaries_path", **options)
  end

  def v2_namespaced_product_summaries_path(**options)
    # Flattened: /product_summaries is canonical, so emit it rather than the
    # namespaced URL that would only 301 back here.

    d = @pos_setting_sys_type_downcase
    return '#' if d.blank?

    v2_route("v2_#{d}_product_summaries_path", **options)
  end

  def v2_namespaced_accounts_summaries_path(**options)
    # Flattened: /accounts_summaries is canonical, so emit it rather than the
    # namespaced URL that would only 301 back here.

    d = @pos_setting_sys_type_downcase
    return '#' if d.blank?

    v2_route("v2_#{d}_accounts_summaries_path", **options)
  end

  def v2_namespaced_accounts_dashboard_path(**options)
    d = @pos_setting_sys_type_downcase
    return '#' if d.blank?

    v2_route("dashboard_v2_#{d}_accounts_summaries_path", **options)
  end

  def v2_namespaced_accounts_calendar_month_path(**options)
    d = @pos_setting_sys_type_downcase
    return '#' if d.blank?

    v2_route("calendar_month_v2_#{d}_accounts_summaries_path", **options)
  end

  def v2_namespaced_contract_summaries_path(**options)
    # Flattened: /contract_summaries is canonical, so emit it rather than the
    # namespaced URL that would only 301 back here.

    d = @pos_setting_sys_type_downcase
    return '#' if d.blank?

    v2_route("v2_#{d}_contract_summaries_path", **options)
  end

  def v2_namespaced_staff_summaries_path(**options)
    # Flattened: /staff_summaries is canonical, so emit it rather than the
    # namespaced URL that would only 301 back here.

    d = @pos_setting_sys_type_downcase
    return '#' if d.blank?

    v2_route("v2_#{d}_staff_summaries_path", **options)
  end

  def v2_namespaced_staff_dashboard_path(**options)
    d = @pos_setting_sys_type_downcase
    return '#' if d.blank?

    v2_route("dashboard_v2_#{d}_staff_summaries_path", **options)
  end

  def v2_namespaced_staff_calendar_month_path(**options)
    d = @pos_setting_sys_type_downcase
    return '#' if d.blank?

    v2_route("calendar_month_v2_#{d}_staff_summaries_path", **options)
  end

  # A money figure for a .crm-fig tile: the whole part at full size, the cents
  # small and muted after it (the ledger is kept in whole units, so the
  # decimals would otherwise be as loud as the amount).
  def crm_money_figure(amount, precision: 2)
    whole, cents = number_with_precision(amount.to_f, precision: precision, delimiter: ',')
                     .to_s.split('.')

    return tag.span(whole) if cents.blank?

    safe_join([whole, tag.span(".#{cents}", class: "crm-fig-unit")])
  end

  def v2_namespaced_user_summaries_path(**options)
    # Flattened: /user_summaries is canonical, so emit it rather than the
    # namespaced URL that would only 301 back here.

    d = @pos_setting_sys_type_downcase
    return '#' if d.blank?

    v2_route("v2_#{d}_user_summaries_path", **options)
  end

  def v2_namespaced_users_dashboard_path(**options)
    d = @pos_setting_sys_type_downcase
    return '#' if d.blank?

    v2_route("dashboard_v2_#{d}_user_summaries_path", **options)
  end

  def v2_namespaced_users_calendar_month_path(**options)
    d = @pos_setting_sys_type_downcase
    return '#' if d.blank?

    v2_route("calendar_month_v2_#{d}_user_summaries_path", **options)
  end

  # The Summaries roll-up: one group collecting every summary landing page.
  # These stay duplicated as each operational group's own "Summary" child --
  # this is a shortcut to them, not a move.
  def v2_sidebar_summary_paths
    [
      "/crm-summary", # every CRM Summary tab, not just the dashboard
      v2_route("v2_#{@pos_setting_sys_type_downcase}_sales_path"),
      v2_namespaced_purchase_summaries_path,
      v2_namespaced_expense_summaries_path,
      v2_namespaced_product_summaries_path
    ]
  end

  # Every path the CRM group covers. Built once here rather than repeated in
  # the sidebar's aria-expanded and .show conditions.
  def v2_sidebar_crm_paths
    return [] if @pos_setting_sys_type_downcase.blank?

    d = @pos_setting_sys_type_downcase
    [
      "/crm-summary", # every CRM Summary tab, not just the dashboard
      "/user-performance",
      "/dangerous-zone",
      v2_route("v2_#{@pos_setting_sys_type_downcase}_pools_path"),
      v2_route("v2_#{@pos_setting_sys_type_downcase}_leads_path"),
      v2_route("v2_#{d}_team_members_path"),
      v2_route("unassigned_leads_v2_#{@pos_setting_sys_type_downcase}_leads_path"),
      "/leads/lead_killer",
      v2_route("v2_#{@pos_setting_sys_type_downcase}_follow_ups_path"),
      "/automations"
    ] + v2_sidebar_crm_settings_paths
  end

  def v2_sidebar_crm_open?
    v2_sidebar_path_active?(*v2_sidebar_crm_paths)
  end

  # --- CRM-catalogue sidebar -------------------------------------------------
  #
  # A CRM tenant runs a pipeline and never raises an invoice: on aazestate
  # (sys_type Dealer) purchase_sale_details, purchase_sale_items, products,
  # expense_entries, keepr_postings, staffs and contracts are ALL empty, while
  # leads, sys_users and follow_ups carry the business. The V2 sidebar offers
  # ~87 destinations there, and roughly 60 of them open an empty table.
  #
  # These are the sections that survive. Everything not listed is hidden on a
  # CRM tenant and untouched everywhere else, so this cannot affect POS.
  #
  # Nothing is REMOVED from the markup — the sections are wrapped in a single
  # guard, so turning a tenant back into a full POS tenant restores the menu
  # with no view changes. Kept here beside the other sidebar helpers rather
  # than in DashboardHelper because the sidebar renders on every page, not just
  # the dashboard.
  # 'expense' is here despite expense_entries/expenses/expense_vouchers all
  # being empty on aazestate today. The other hidden sections are hidden
  # because a CRM tenant structurally never uses them — it raises no invoices,
  # holds no stock, runs no production. Expenses are different: an agency does
  # incur them, the module works (all five pages render), and the tables are
  # empty only because nothing has been entered yet. Hiding it would stop the
  # first entry ever being made.
  # 'sale' is here for Sale Deals, which is a Dealer-only module: the Re-Sale
  # and Fresh Sale property deal lists (plot size, project, allotment letter,
  # stamp duty). It is the one part of the Sale section a CRM tenant does use —
  # a property agency trades deals even though it raises no invoices — and the
  # section is the only place those two entries belong.
  #
  # On a CRM tenant the Sale group shows ONLY those two deal lists — Summary,
  # Orders List, Invoices List, Cancel Orders, Sales Return and the two
  # placeholder links are left out in _v2_sidebar.html.erb, since an agency
  # raises no orders or invoices.
  CRM_SIDEBAR_SECTIONS = %w[
    summaries crm sale users expense general_settings system_settings
  ].freeze

  # True when this section should render. Non-CRM tenants always get
  # everything, which is what keeps this change inert for POS.
  #
  # Gated on dashboard_catalogue, NOT dashboard_crm?. The latter is a
  # helper_method exposed by the DashboardCrm concern, and DashboardController
  # is the only controller that includes it — so `respond_to?(:dashboard_crm?)`
  # was false on every other page, this returned true for every section, and a
  # CRM tenant's sidebar grew the money groups the moment it navigated off the
  # dashboard. The menu changed shape depending on where you were standing.
  #
  # dashboard_catalogue lives in DashboardHelper, so every view can reach it,
  # and it is the same DASHBOARD_CATALOGUE_BY_SYS_TYPE lookup dashboard_crm?
  # performs — the catalogue is still decided in one place.
  def v2_sidebar_section_visible?(section)
    return true unless dashboard_catalogue == 'crm'

    CRM_SIDEBAR_SECTIONS.include?(section.to_s)
  end

  # --- Kiln sections (batha tenants) -----------------------------------------
  #
  # The daily books and wage books had no menu entry at all: they were only
  # reachable from the dashboard's module tiles and from each other. Shown for
  # batha tenants only — on every other sys_type these controllers render
  # Factory / POS variants that have their own entry points.
  #
  # Which entry is active is decided by controller + action rather than by
  # path prefix: the Pathair list is /daily_books, a prefix of every other
  # daily-book URL, and a Khakar or Nakasi book's detail page is
  # /daily_books/:id/show_khakar for both.
  def batha_sidebar?
    pos_setting_sys_type == 'batha'
  end

  def batha_sidebar_entry
    return nil unless batha_sidebar?

    case controller_path
    when 'daily_books'
      case action_name
      when 'index', 'new', 'edit', 'show', 'create', 'update' then :book_pathair
      when 'index_khakar', 'new_khakar', 'stock_new_khakar', 'edit_khakar', 'stock_edit_khakar' then :book_khakar
      when 'index_nakasi', 'new_nakasi', 'edit_nakasi' then :book_nakasi
      when 'show_khakar'
        @daily_book&.department_id.present? && @daily_book.department_id == Department.order(:id).third&.id ? :book_nakasi : :book_khakar
      when 'production_report' then :book_report
      when 'total_production_report' then :book_total_report
      end
    when 'salary_details'
      { 'index_batha' => :wage_pathair, 'index_khakar' => :wage_khakar, 'index_nakasi' => :wage_nakasi,
        'index_vehicle' => :wage_vehicle, 'index' => :wage_all, 'show' => :wage_all, 'edit' => :wage_all,
        'advance_all' => :wage_credit, 'new' => :wage_return }[action_name]
    end
  end

  def batha_sidebar_active?(*keys)
    keys.include?(batha_sidebar_entry)
  end

  # Titles follow the tenant's own department names, by position (the rule
  # every kiln screen uses); the stage name is the fallback.
  def batha_sidebar_stage_titles
    @batha_sidebar_stage_titles ||= begin
      titles = Department.order(:id).limit(4).pluck(:title)
      %w[Pathair Khakar Nakasi Munshi].each_with_index.map { |fb, i| titles[i].presence || fb }
    end
  end

  def v2_sidebar_crm_settings_paths
    return [] if @pos_setting_sys_type_downcase.blank?

    d = @pos_setting_sys_type_downcase
    [
      v2_route("v2_#{d}_task_types_path"),
      v2_route("v2_#{@pos_setting_sys_type_downcase}_deal_types_path"),
      v2_route("v2_#{@pos_setting_sys_type_downcase}_lead_statuses_path"),
      v2_route("v2_#{@pos_setting_sys_type_downcase}_lead_sources_path"),
      v2_route("v2_#{@pos_setting_sys_type_downcase}_lead_projects_path"),
      v2_route("v2_#{@pos_setting_sys_type_downcase}_client_statuses_path")
    ]
  end

  def v2_sidebar_crm_settings_open?
    v2_sidebar_path_active?(*v2_sidebar_crm_settings_paths)
  end

  # Sale / purchase groups. Both sides share the same two pos/ controllers --
  # sale: true is the only thing separating them -- so every check tests the
  # param alongside the path.
  #
  # Orders and Invoices used to be two sidebar groups per side (four in all).
  # They are one group per side now, so each of these answers "is the current
  # page anywhere on this side?" rather than "which half of it". The old
  # per-half predicates are gone; the ransack status filter that Cancel Orders
  # carries no longer needs testing here because both halves live in the same
  # collapsible.
  def v2_sidebar_sale_open?
    return true if v2_sidebar_path_active?(v2_route("v2_#{@pos_setting_sys_type_downcase}_sales_path"))
    return true if v2_sidebar_path_active?(sale_deals_path)
    return true if respond_to?(:orders_list_path) && v2_sidebar_path_active?(orders_list_path(sale: true))
    # Damage / Settlement: /sale_settlements and /v2/<type>/sale_settlements/...
    return true if controller_name == 'sale_settlements'
    return false if @pos_setting_sys_type_downcase.blank?

    d = @pos_setting_sys_type_downcase
    # sale_returns is only routed for tenant modules that define it.
    respond_to?("v2_#{d}_sale_returns_path") &&
      v2_sidebar_path_active?(v2_route("v2_#{d}_sale_returns_path"))
  end

  def v2_sidebar_purchase_open?
    return true if v2_sidebar_path_active?(v2_namespaced_purchase_summaries_path)
    return true if respond_to?(:orders_list_path) && v2_sidebar_path_active?(orders_list_path(sale: false))
    return true if controller_name == 'purchase_settlements'
    return false if @pos_setting_sys_type_downcase.blank?

    d = @pos_setting_sys_type_downcase
    [("v2_#{d}_purchases_path" if respond_to?("v2_#{d}_purchases_path")),
     ("v2_#{d}_purchase_returns_path" if respond_to?("v2_#{d}_purchase_returns_path"))]
      .compact.any? { |h| v2_sidebar_path_active?(send(h)) }
  end

  def v2_sidebar_path_active?(*paths)
    request.path.start_with?(*paths.compact)
  end

  # Fragment-cache busting for menu visibility. Prefer the permissions already
  # loaded in default_accees; fall back to SQL only when that set is missing.
  def user_permissions_cache_version
    return @user_permissions_cache_version if instance_variable_defined?(:@user_permissions_cache_version)

    return unless current_user

    current_user.user_permissions.maximum(:updated_at)&.to_i
  end

  def v2_sidebar_templates_paths
    return [] if @pos_setting_sys_type_downcase.blank?

    d = @pos_setting_sys_type_downcase
    [
      v2_route("v2_#{@pos_setting_sys_type_downcase}_csv_templates_path"),
      v2_route("v2_#{@pos_setting_sys_type_downcase}_pdf_templates_path"),
      v2_route("v2_#{@pos_setting_sys_type_downcase}_pdf_template_elements_path")
    ]
  end

  def v2_sidebar_templates_open?
    v2_sidebar_path_active?(*v2_sidebar_templates_paths)
  end

  def v2_sidebar_system_settings_paths
    paths = [pos_settings_path, pos_settings_databases_path, bd_backups_path, helps_path, sms_index_path, branches_path]
    if @pos_setting_sys_type_downcase.present?
      d = @pos_setting_sys_type_downcase
      paths += [
        v2_route("v2_#{@pos_setting_sys_type_downcase}_csv_templates_path"),
        v2_route("v2_#{@pos_setting_sys_type_downcase}_pdf_templates_path"),
        v2_route("v2_#{@pos_setting_sys_type_downcase}_pdf_template_elements_path"),
        v2_route("v2_#{@pos_setting_sys_type_downcase}_reports_path"),
        v2_route("v2_#{@pos_setting_sys_type_downcase}_users_path")
      ]
    end
    paths
  end

  def v2_sidebar_system_settings_open?
    v2_sidebar_path_active?(*v2_sidebar_system_settings_paths) || params[:menu] == 'system_settings'
  end

  def v2_sidebar_system_settings_submenu_open?
    paths = [pos_settings_path]
    if @pos_setting_sys_type_downcase.present?
      d = @pos_setting_sys_type_downcase
      paths += [
        v2_route("v2_#{@pos_setting_sys_type_downcase}_csv_templates_path"),
        v2_route("v2_#{@pos_setting_sys_type_downcase}_pdf_templates_path"),
        v2_route("v2_#{@pos_setting_sys_type_downcase}_pdf_template_elements_path"),
        v2_route("v2_#{@pos_setting_sys_type_downcase}_reports_path")
      ]
    end
    v2_sidebar_path_active?(*paths)
  end

  def v2_sidebar_general_settings_open?
    params[:menu] == 'general_settings' || v2_sidebar_templates_open?
  end

  def v2_sidebar_profit_report_paths
    [
      reports_chart_path,
      reports_trial_balance_path,
      reports_total_expense_path,
      reports_chart_of_account_path,
      reports_sale_report_path,
      reports_product_report_path,
      profit_reports_path,
      reports_stock_report_path
    ]
  end

  def v2_sidebar_profit_report_open?
    v2_sidebar_path_active?(*v2_sidebar_profit_report_paths) || params[:menu] == 'profit_report'
  end

  def v2_sidebar_staff_settings_open?
    params[:menu] == 'staff_settings'
  end

  def v2_sidebar_users_settings_open?
    return params[:menu] == 'users_settings' if @pos_setting_sys_type_downcase.blank?

    v2_sidebar_path_active?(
      v2_route("v2_#{@pos_setting_sys_type_downcase}_user_types_path"),
      v2_route("v2_#{@pos_setting_sys_type_downcase}_user_groups_path")
    ) || params[:menu] == 'users_settings'
  end

  # All Records tab: sort via +q+ and never carry archived +tab+ / +d+ params from a prior visit.
  def listing_sort_link(search, attribute, *args, &block)
    tab_options = { tab: nil }
    tab_options[:page] = params[:page] if params[:page].present?
    tab_options[:limit] = params[:limit] if params[:limit].present?

    if args.length >= 2 && args[1].is_a?(Hash)
      args[1] = args[1].to_h.merge(tab_options)
    elsif args.length == 1 && args[0].is_a?(String)
      args.insert(1, tab_options)
    else
      args.unshift(tab_options)
    end

    sort_link(search, attribute, *args, &block)
  end

  # Archived tab listings use Ransack +d+ and must keep +tab=archived+ on sort/pagination.
  def archived_sort_link(deleted_search, attribute, *args, &block)
    deleted_search.context.search_key = :d

    tab_options = { tab: 'archived' }
    tab_options[:page] = params[:page] if params[:page].present?
    tab_options[:limit] = params[:limit] if params[:limit].present?

    if args.length >= 2 && args[1].is_a?(Hash)
      args[1] = args[1].to_h.merge(tab_options)
    elsif args.length == 1 && args[0].is_a?(String)
      args.insert(1, tab_options)
    else
      args.unshift(tab_options)
    end

    sort_link(deleted_search, attribute, *args, &block)
  end

  # One sort link for all four tabs of a CRM index (All records / Payables /
  # Receivables / Archived), so they can share a single table partial.
  #
  # The tabs sort through different scopes and so need different links:
  #
  #   search                  the index action, Ransack key +q+
  #   archived                the index action, Ransack key +d+, keeps tab=archived
  #   payable / receiveable   their own actions, whose response is a .js.erb that
  #                           re-renders just the pane — so the link has to go out
  #                           remote (crm_scaffold.js intercepts it) or the browser
  #                           would navigate to the empty payable.html.erb
  def crm_sort_link(search, attribute, tab: nil, **html_options)
    html_options = { class: 'crm-sort' }.merge(html_options)

    case tab.to_s
    when 'archived'
      archived_sort_link(search, attribute, '', {}, html_options)
    when 'payable', 'receiveable', 'only_credit', 'only_debit'
      url_options = { page: params[:page].presence, limit: params[:limit].presence }.compact
      sort_link(search, attribute, '', url_options,
                html_options.merge(data: { remote: true, turbo: false }))
    else
      listing_sort_link(search, attribute, '', {}, html_options)
    end
  end

  # A `json` column rendered for a textarea or a <pre>.
  #
  # The template modules edit four of these by hand (csv_templates#header and
  # #extra_settings, pdf_templates#extra_settings, and the #default_content both
  # write on create). Their forms printed the column straight into the textarea,
  # which for a json column means Hash#to_s -- `{"a"=>"b"}`, Ruby's inspect
  # syntax, not JSON. Saving that back did not round-trip: ActiveRecord::Type::
  # Json#serialize JSON-encodes whatever string it is handed, so a hash that had
  # been edited once came back as a json *string* holding the inspect text, and
  # every subsequent edit nested it one level deeper.
  #
  # Pretty-printing real JSON here is what breaks that cycle: what the textarea
  # shows now parses back to the same structure it came from.
  #
  # A String is passed through untouched -- these columns hold free text on some
  # rows (an `instruction` pasted in, an `extra_settings` that was never JSON),
  # and reformatting it would be a silent edit.
  def json_field_value(value)
    return '' if value.nil?
    return value if value.is_a?(String)

    JSON.pretty_generate(value)
  rescue StandardError
    value.to_s
  end

  # The record a polymorphic association points at, or nil if its type names a
  # class that does not exist.
  #
  # Payment#paymentable_type carries "Sale" on rows in this data, and there is
  # no Sale model — app/models/sale.rb does not exist. Touching .paymentable on
  # one of those raises NameError, which took the whole payments list down with
  # it. The list never hit it before only because its default filter is the last
  # week and those rows are older; the Archived tab, which is not date-filtered,
  # hits them immediately.
  #
  # This keeps the page up and shows the raw type instead. It is NOT a fix for
  # the missing model — payments against it cannot link back to their source
  # until that exists.
  def safe_polymorphic(record, association = :paymentable)
    record.public_send(association)
  rescue NameError
    nil
  end

  # ---------------------------------------------------------------------------
  # Tailwind-shell UI helpers
  #
  # Shared class strings for pages served through the Bootstrap-free shell
  # (see ApplicationController::TAILWIND_PAGES). Kept here rather than repeated
  # inline so every converted page uses the same tokens.
  # ---------------------------------------------------------------------------

  # A row in a dropdown/action menu.
  def dz_menu_item(tone = :default)
    base = "block px-3.5 py-2 text-[0.84rem] transition-colors"
    case tone.to_sym
    when :danger  then "#{base} font-semibold text-danger hover:bg-danger-soft"
    when :success then "#{base} font-semibold text-success hover:bg-success-soft"
    else "#{base} text-text hover:bg-canvas hover:text-ink"
    end
  end

  # Buttons.
  def dz_btn(variant = :primary)
    base = "inline-flex items-center gap-1.5 rounded-[10px] px-4 py-2 text-[0.85rem] font-semibold " \
           "transition-colors focus:outline-none focus:ring-4"
    case variant.to_sym
    when :primary then "#{base} bg-accent text-white hover:bg-[#1d4fd8] focus:ring-accent/20"
    when :danger  then "#{base} bg-danger text-white hover:bg-[#b91c1c] focus:ring-danger/20"
    else "#{base} border border-line bg-card text-ink hover:bg-canvas focus:ring-accent/10"
    end
  end

  # Form controls.
  def dz_input
    "w-full rounded-[10px] border border-line bg-canvas px-3 py-2 text-[0.88rem] text-text " \
    "placeholder:text-faint focus:border-accent focus:bg-card focus:outline-none focus:ring-4 focus:ring-accent/10"
  end

  def dz_label
    "mb-1.5 block text-[0.72rem] font-bold uppercase tracking-wider text-faint"
  end

  # Options for the "Per page" select.
  #
  # The list every index page carried inline was [5, 10, 15, 20, 25, 50, 100]:
  # it started at 5, which is not a useful page of a table, and stopped at 100,
  # so a several-hundred-row result could only be reviewed by paging. These
  # start where a page becomes worth reading and go up to 1000.
  #
  # `current` is appended when it is not one of them, so a value already stored
  # in PosSetting#custom_pagination for a controller — or one someone has in a
  # bookmarked ?limit= — still appears as the selected option instead of the
  # select silently snapping to a different size than the page is showing.
  PER_PAGE_OPTIONS = [25, 50, 100, 250, 500, 1000].freeze

  def crm_per_page_options(current = nil)
    current = current.to_i
    return PER_PAGE_OPTIONS if current.zero? || PER_PAGE_OPTIONS.include?(current)

    (PER_PAGE_OPTIONS + [current]).sort
  end

  # Is the current request inside `base`, matching on whole path SEGMENTS?
  #
  # The sidebar tested this with `request.path.start_with?(base)`, which matches
  # any route that merely begins with the same characters — so
  # /v2/pos/accounts_summaries matched /v2/pos/accounts and the Accounts
  # "Summary" and "List" items both lit up on the summary page. The same
  # collision exists for /v2/pos/sales vs /v2/pos/sales_invoices.
  #
  # A path is "inside" a base when it IS the base or continues with a "/".
  # Query strings and a trailing slash on either side are ignored.
  def path_within?(path, base)
    return false if base.blank?

    path = path.to_s.split("?").first.to_s.chomp("/")
    base = base.to_s.split("?").first.to_s.chomp("/")
    return false if base.empty?

    path == base || path.start_with?("#{base}/")
  end

  # The same test against the current request, for the sidebar's `active` flags.
  #
  # `except:` excludes paths that sit UNDER a base but belong to a different
  # menu item. A resource's collection actions are siblings of :id — the
  # reports live at /keepr_accounts/cash_flow_keepr, right beside
  # /keepr_accounts/:id — so plain nesting cannot tell "a record inside Chart
  # of Account" from "the Cash Flow report". Without this, Chart of Account lit
  # up on all four report pages at once, alongside the report's own entry.
  #
  # Prefix matching is still what the other items want (Journal stays active on
  # /keepr_journals/5/edit), so this narrows one caller rather than changing
  # the rule for everybody.
  def current_path_within?(*bases, except: nil)
    return false if Array(except).compact.any? { |ex| path_within?(request.path, ex) }

    bases.flatten.compact.any? { |base| path_within?(request.path, base) }
  end

end
