# frozen_string_literal: true

module DashboardHelper
  # --- catalogues -----------------------------------------------------------
  #
  # A catalogue is what a tenant DOES; sys_type is the label it was sold under.
  # The dashboard varies by the former, so several sys_types can share one
  # dashboard rather than each needing its own view tree.
  #
  # 'crm' is the first catalogue split out. A CRM tenant runs a pipeline and
  # never raises an invoice: on aazestate (sys_type Dealer) purchase_sale_
  # details, products, expense_entries, keepr_postings and staffs are all empty
  # while leads (13,425), sys_users (13,364) and follow_ups (6,236) carry the
  # business. Pointing it at the POS dashboard renders a page of zeros, which
  # is why this map exists instead of another entry in the scope table below.
  #
  # Anything not listed falls through to its sys_type scope and then to 'pos',
  # so adding a catalogue never changes an existing tenant's dashboard.
  DASHBOARD_CATALOGUE_BY_SYS_TYPE = {
    'Dealer' => 'crm'
  }.freeze

  DASHBOARD_SCOPE_BY_SYS_TYPE = {
    'batamega' => 'batamega',
    'Draw' => 'draw',
    'FastFood' => 'fast_food',
    'batha' => 'batha_production',
    'CustomClear' => 'custom_clear',
    'HousingScheme' => 'housing_scheme',
    'Tower' => 'tower',
    'Dealer' => 'dealer',
    'ColdStorage' => 'cold_storage',
    'industry' => 'industry',
    'MobileShop' => 'mobile_shop',
    'CameraShop' => 'camera_shop',
    'Factory' => 'factory',
    'SaleMan' => 'sale_man',
    'Taxi' => 'taxi',
    'PhoneShop' => 'phone_shop',
    'OilStation' => 'oil_station'
  }.freeze

  # The catalogue this tenant's dashboard is built from, or nil when it has
  # none and falls back to its per-sys_type scope.
  def dashboard_catalogue
    DASHBOARD_CATALOGUE_BY_SYS_TYPE[pos_setting_sys_type]
  end

  # dashboard_crm? is NOT defined here. DashboardCrm exposes it as a
  # helper_method from the controller, and a definition in this module would
  # take precedence over that one — leaving the controller and the view
  # deciding the catalogue by two different code paths. Views calling
  # dashboard_crm? get the controller's.

  # The view directory under dashboard/. Catalogue wins over sys_type: a
  # Dealer tenant resolves to 'crm', not 'dealer'.
  def dashboard_view_scope
    return dashboard_catalogue if dashboard_catalogue

    DASHBOARD_SCOPE_BY_SYS_TYPE[pos_setting_sys_type] ||
      (v2_route_namespace == 'taxi' ? 'taxi' : nil) ||
      'pos'
  end

  # --- role dashboards (DashboardRole) --------------------------------------

  # Page heading per role. Owner and admin keep the plain "Dashboard": theirs
  # is the page every other one is a cut of.
  ROLE_DASHBOARD_TITLES = {
    system_operator: 'Companies',
    staff:           'Staff Dashboard',
    salesman:        'My Sales',
    editor:          'Catalogue',
    team_member:     'My Tasks',
    visitor:         'Overview'
  }.freeze

  # Stroke paths on a 24px grid for the role dashboards' cards.
  ROLE_DASHBOARD_ICONS = {
    sales:     'M3 17l6-6 4 4 8-8m0 0h-5m5 0v5',
    purchases: 'M3 3h2l2.4 12.2a2 2 0 0 0 2 1.6h7.9a2 2 0 0 0 2-1.6L21 7H6M9 21a1 1 0 1 0 0-2 1 1 0 0 0 0 2Zm9 0a1 1 0 1 0 0-2 1 1 0 0 0 0 2Z',
    transfer:  'M4 7h11m0 0-3-3m3 3-3 3M20 17H9m0 0 3 3m-3-3 3-3',
    box:       'M21 8l-9-5-9 5 9 5 9-5Zm0 0v8l-9 5m0-8v8M3 8v8l9 5',
    alert:     'M12 9v4m0 4h.01M10.3 3.9 1.8 18a2 2 0 0 0 1.7 3h17a2 2 0 0 0 1.7-3L13.7 3.9a2 2 0 0 0-3.4 0Z',
    users:     'M16 19v-1a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v1M9 10a3 3 0 1 0 0-6 3 3 0 0 0 0 6Zm13 9v-1a4 4 0 0 0-3-3.87M16 4.13a3 3 0 0 1 0 5.74',
    calendar:  'M8 3v4m8-4v4M3 11h18M5 5h14a2 2 0 0 1 2 2v12a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V7a2 2 0 0 1 2-2Z',
    check:     'M5 13l4 4L19 7',
    tag:       'M7 7h.01M3 7v5l9 9 9-9-9-9H7a4 4 0 0 0-4 4Z',
    building:  'M3 21h18M5 21V5a2 2 0 0 1 2-2h10a2 2 0 0 1 2 2v16M9 7h1m4 0h1M9 11h1m4 0h1M9 15h1m4 0h1',
    money:     'M12 6v12m3-9.5c0-1.1-1.34-2-3-2s-3 .9-3 2 1.34 2 3 2 3 .9 3 2-1.34 2-3 2-3-.9-3-2'
  }.freeze

  def role_dashboard_icon(name)
    tag.svg(tag.path(d: ROLE_DASHBOARD_ICONS.fetch(name), stroke: 'currentColor', 'stroke-width': 2,
                     'stroke-linecap': 'round', 'stroke-linejoin': 'round'),
            viewBox: '0 0 24 24', fill: 'none', xmlns: 'http://www.w3.org/2000/svg', 'aria-hidden': 'true')
  end

  # A flattened list route, or nil when this install has none — the card then
  # renders as plain text (crm_link_to).
  def role_dashboard_path(resource, **params)
    helper = "flattened_#{resource}_path"
    respond_to?(helper) ? public_send(helper, **params) : nil
  end

  # Drill-down links for the CRM dashboard.
  #
  # Lead and follow-up routes are per-tenant (v2_dealer_leads_path,
  # v2_pos_leads_path, ...), built from the downcased sys_type exactly as
  # ApplicationHelper does. Returns nil when the namespace or the route is
  # missing so a card renders as plain text rather than raising — the CRM
  # catalogue is meant to cover sys_types beyond Dealer, and not all of them
  # will have every v2 route registered.
  def crm_path_for(resource, **params)
    # Flattened resources have a canonical plain URL, so prefer it: this one
    # helper builds every funnel and stat-card link on the CRM dashboard. The
    # flat helper takes the same params, so ransack filters survive.
    flat = "flattened_#{resource}_path"
    return public_send(flat, **params) if respond_to?(flat)

    slug = @pos_setting_sys_type_downcase.presence ||
           pos_setting_sys_type.to_s.downcase.presence
    return nil if slug.blank?

    helper = "v2_#{slug}_#{resource}_path"
    return nil unless respond_to?(helper)

    public_send(helper, **params)
  rescue ActionController::UrlGenerationError, NoMethodError
    nil
  end

  # Wraps content in a link only when the route resolved.
  def crm_link_to(path, **options, &block)
    return tag.div(capture(&block), **options) if path.blank?

    link_to(path, **options, &block)
  end

  # Namespaced sys_users collection routes (payable / receiveable) differ per
  # business type and some trims of routes.rb only register one namespace (e.g.
  # taxi). Fall back to the top-level sys_users routes when needed.
  def dashboard_payable_sys_users_path(**options)
    dashboard_namespaced_sys_users_path(:payable, **options)
  end

  def dashboard_receiveable_sys_users_path(**options)
    dashboard_namespaced_sys_users_path(:receiveable, **options)
  end

  def dashboard_partial_exists?(partial_name, scope = nil)
    scope ||= dashboard_view_scope
    lookup_context.template_exists?("dashboard/#{scope}/#{partial_name}", [], true)
  end

  def render_dashboard_partial(partial_name, scope: nil, **options)
    scope ||= dashboard_view_scope
    partial_path = "dashboard/#{scope}/#{partial_name}"
    render(partial_path, **options) if lookup_context.template_exists?(partial_path, [], true)
  end

  def dashboard_first_existing_partial(candidates, scope = nil)
    scope ||= dashboard_view_scope
    candidates.find { |name| dashboard_partial_exists?(name, scope) }
  end

  def dashboard_stats_partial_name(scope = nil)
    dashboard_first_existing_partial(%w[stats_cards stats_card], scope)
  end

  def dashboard_analytics_links_partial_name(scope = nil)
    dashboard_first_existing_partial(%w[analytics analytics_hss], scope)
  end

  def dashboard_stock_partial_name(scope = nil)
    dashboard_first_existing_partial(%w[stock stock_card], scope)
  end

  def dashboard_primary_chart_partial_name(scope = nil)
    dashboard_first_existing_partial(%w[sale_report installment_report], scope)
  end

  def dashboard_purchase_chart_partial_name(scope = nil)
    dashboard_first_existing_partial(%w[purchase_report purschase_report purchase_report_hs], scope)
  end

  def dashboard_combine_reports_partial_path(scope = nil)
    scope ||= dashboard_view_scope
    if dashboard_partial_exists?('combine_reports', scope)
      "dashboard/#{scope}/combine_reports"
    elsif scope == 'cold_storage'
      'dashboard/pos/combine_reports'
    end
  end

  def dashboard_batha_extra_chart_partials
    %w[production production_report production_details pathair_report kahkar_report]
  end

  # Money for the dashboard: delimited, and decimals only when they carry
  # information (so 334400.0 reads "334,400", not "334,400.0").
  def dashboard_amount(value)
    number = value.to_f.round(2)
    if (number - number.round).abs < 0.005
      number_with_delimiter(number.round)
    else
      number_with_delimiter(format('%.2f', number))
    end
  end

  # Points for the inline SVG sparklines on the KPI cards. Returns
  # [polyline_points, polygon_points] for a w×h viewBox, or nil when there is
  # no usable data (all zeros / fewer than 2 points).
  def dashboard_sparkline_points(values, width: 120, height: 30)
    values = Array(values).map(&:to_f)

    # Callers pass a month-to-date slice, which is a single point on the 1st of
    # the month — every sparkline on the dashboard then disappeared for a day.
    # A lone value is a flat line at its own height, which is the honest
    # picture of "one day of data" and keeps the cards intact.
    values = [values.first, values.first] if values.length == 1

    return nil if values.length < 2 || values.all?(&:zero?)

    max = values.max
    min = values.min
    span = (max - min).zero? ? 1.0 : max - min
    step = width.to_f / (values.length - 1)
    pad = 2.0

    points = values.each_with_index.map do |v, i|
      x = (i * step).round(2)
      y = (pad + (height - 2 * pad) * (1 - (v - min) / span)).round(2)
      "#{x},#{y}"
    end

    line = points.join(' ')
    area = "0,#{height} #{line} #{width},#{height}"
    [line, area]
  end

  # --- KPI cards (period-linked to dashboard Filter) ------------------------

  def dashboard_kpi_window
    @dashboard_kpi_window || V2::Analytics::FinancialOverviewPayload.window_info(period: '30d')
  end

  def dashboard_kpi_date_filter
    w = dashboard_kpi_window
    {
      'q[created_at_gteq]': w[:from].strftime('%Y-%m-%d'),
      'q[created_at_lteq]': w[:to].strftime('%Y-%m-%d')
    }
  end

  def dashboard_kpi_single_day?
    dashboard_kpi_window[:period] == 'today' && dashboard_kpi_window[:days] == 1
  end

  def dashboard_kpi_metric_label(name)
    dashboard_kpi_single_day? ? "#{name} Today" : name
  end

  def dashboard_kpi_previous_caption
    w = dashboard_kpi_window
    return 'Yesterday' if dashboard_kpi_single_day?

    same = w[:prev_from].year == w[:prev_to].year
    "#{w[:prev_from].strftime(same ? '%-d %b' : '%-d %b %Y')} – #{w[:prev_to].strftime('%-d %b %Y')}"
  end

  def dashboard_kpi_in_period_suffix
    dashboard_kpi_single_day? ? 'today' : 'in period'
  end

  def dashboard_kpi_out_flow_meta
    dashboard_kpi_single_day? ? 'Paid out today' : "Paid out · #{dashboard_kpi_window[:period_label]}"
  end

  def dashboard_kpi_in_flow_meta
    dashboard_kpi_single_day? ? 'Received today' : "Received · #{dashboard_kpi_window[:period_label]}"
  end

  def dashboard_kpi_transfer_meta
    if dashboard_kpi_single_day?
      'Awaiting confirmation'
    else
      "Awaiting confirmation · #{dashboard_kpi_window[:period_label]}"
    end
  end

  def dashboard_kpi_receivable_meta
    "On credit · #{dashboard_kpi_window[:period_label]}"
  end

  def dashboard_kpi_payable_meta
    "On credit · #{dashboard_kpi_window[:period_label]}"
  end

  def dashboard_kpi_confirm_index_path
    confirm_index_path(dashboard_kpi_date_filter)
  end

  # --- analytics sections ---------------------------------------------------

  # Compact money for dense panels: 1.88M / 215.6K / 940. Full precision stays
  # in the title attribute at the call site, so hovering still gives the exact
  # figure. Used where a column has to hold a dozen values without wrapping;
  # dashboard_amount stays the choice for headline figures.
  def dza_money(value)
    n = value.to_f
    sign = n.negative? ? '-' : ''
    a = n.abs

    if a >= 10_000_000
      "#{sign}#{(a / 1_000_000).round(1)}M"
    elsif a >= 1_000_000
      "#{sign}#{(a / 1_000_000).round(2)}M"
    elsif a >= 10_000
      "#{sign}#{(a / 1_000).round(1)}K"
    else
      "#{sign}#{number_with_delimiter(a.round)}"
    end
  end

  # A percentage change rendered as caret + figure. nil means "no comparable
  # previous period" (see FinancialOverviewPayload#pct_change) and renders as a
  # dash rather than 0%, because those mean different things.
  def dza_delta(change, invert: false)
    return tag.span('—', class: 'dza-delta dza-delta--flat') if change.nil?

    up = change.to_f.positive?
    # For expenses a rise is the bad direction, so the colour flips while the
    # arrow keeps pointing the way the number actually moved.
    good = invert ? !up : up
    cls  = change.to_f.zero? ? 'flat' : (good ? 'up' : 'down')
    path = up ? 'M12 19V5m0 0l-5 5m5-5l5 5' : 'M12 5v14m0 0l5-5m-5 5l-5-5'

    tag.span(class: "dza-delta dza-delta--#{cls}") do
      concat tag.svg(viewBox: '0 0 24 24', fill: 'none', 'aria-hidden': true) {
        tag.path(d: path, stroke: 'currentColor', 'stroke-width': 2.6,
                 'stroke-linecap': 'round', 'stroke-linejoin': 'round')
      }
      concat "#{change.to_f.abs}%"
    end
  end

  # Bar width as a percentage of the row's largest value, floored so a tiny
  # non-zero value still shows a sliver instead of reading as nothing.
  def dza_bar_width(value, max)
    return 0 if max.to_f.zero?

    [[(value.to_f.abs / max.to_f.abs) * 100, 100].min, 1.5].max.round(2)
  end

  # --- module search --------------------------------------------------------

  # Every module the current user can actually open, as
  # [{ name:, path:, group: }], for the search box above the analytics.
  #
  # Built by re-rendering layouts/shared/v2_sidebar and reading its links,
  # which is the same source layouts/shared/_sidebar.html.erb builds the menu
  # from. That indirection is the point: v2_sidebar evaluates every
  # check_is_hidden_by_module / can? guard and every per-tenant route helper
  # itself, so the search offers exactly the destinations this user's menu
  # offers. A hand-written list here would be a second copy of 58 permission
  # checks and would drift the first time a module is added or renamed —
  # and drift in this direction means suggesting a link that 403s.
  #
  # Cached on the same four things the sidebar's own cache is keyed on
  # (tenant, user, permission mtime), minus request.path — the index does not
  # vary by page, and including it would rebuild this per URL. Rendering
  # v2_sidebar is ~110ms, so an uncached call here would double the dashboard's
  # most expensive fragment.
  def dashboard_module_index
    Rails.cache.fetch(
      [
        'dashboard/module-search/v20',
        RequestStore.store[:company_type],
        current_user&.id,
        user_permissions_cache_version
      ],
      expires_in: 12.hours
    ) do
      build_dashboard_module_index
    end
  end

  private

  def dashboard_namespaced_sys_users_path(kind, **options)
    namespace_candidates = [
      v2_route_namespace,
      V2Route::Namespace.from(controller.instance_variable_get(:@pos_setting)&.sys_type),
      'taxi',
      'pos'
    ].filter_map { |ns| ns.to_s.presence }.uniq

    namespace_candidates.each do |ns|
      helper = kind == :receiveable ? :"receiveable_#{ns}_sys_users_path" : :"payable_sys_users_#{ns}_sys_users_path"
      next unless respond_to?(helper)

      return public_send(helper, **options)
    end

    kind == :receiveable ? receiveable_sys_users_path(**options) : payable_sys_users_sys_users_path(**options)
  rescue ActionController::UrlGenerationError, NoMethodError
    kind == :receiveable ? receiveable_sys_users_path(**options) : payable_sys_users_sys_users_path(**options)
  end

  def build_dashboard_module_index
    require 'nokogiri'

    # Sidebar links need v2_route_namespace; set on the controller so the nested
    # render sees the same assigns as the layout.
    ps = controller.instance_variable_get(:@pos_setting) || PosSetting.first
    controller.instance_variable_set(:@pos_setting, ps)
    down = V2Route::Namespace.from(ps&.sys_type)
    controller.instance_variable_set(:@pos_setting_sys_type_downcase, down) if down.present?

    frag = Nokogiri::HTML::DocumentFragment.parse(render('layouts/shared/v2_sidebar'))

    # V2's own search box is a jQuery widget, not a destination.
    frag.css('script, style, .v2-sidebar-search, #v2-search-bar').remove

    seen = {}
    frag.css('a').each_with_object([]) do |a, out|
      href = a['href'].to_s.strip
      # "#" hrefs are Bootstrap collapse toggles — section headers, not pages.
      next if href.empty? || href.start_with?('#', 'javascript:')

      # Only a real .link-text is trusted for the label: several V2 icons are
      # inline SVGs carrying a <title> ("dashboard", "bar-chart-solid"), and a
      # blanket a.text pulls that into the name. Same rule the sidebar uses.
      label = a.at_css('span.link-text')&.text.to_s.strip
      if label.blank?
        copy = a.dup
        copy.css('svg, title, i').remove
        label = copy.text.to_s.squish
      end
      next if label.blank?

      # The same page reached from two menu rows should offer one suggestion.
      next if seen[href]

      seen[href] = true
      out << { name: label, path: href, group: dashboard_module_group(frag, a) }
    end
  end

  # The label of the collapsible section a link sits in ("Sales", "Accounts"),
  # shown beside the suggestion so two same-named rows are distinguishable.
  # Top-level links have no parent section and fall back to "Menu".
  #
  # V2 wires a section to its list the Bootstrap way — <a href="#SomeId"> above
  # <ul id="SomeId"> — so the toggle is found by walking up to the nearest
  # id-bearing <ul> and looking the id back up. The search starts from the
  # fragment, not from node.document: every node in a DocumentFragment shares
  # one bare owner document whose root is not the fragment, so searching the
  # document finds nothing and every link came back "Menu".
  def dashboard_module_group(frag, link)
    list = link.ancestors.find { |n| n.element? && n.name == 'ul' && n['id'].present? }
    return 'Menu' if list.nil?

    toggle = frag.at_css(%(a.dropdown-toggle[href="##{list['id']}"])) ||
             frag.at_css(%(a[href="##{list['id']}"]))
    label = toggle&.at_css('span.link-text')&.text.to_s.strip
    label.presence || 'Menu'
  end
end
