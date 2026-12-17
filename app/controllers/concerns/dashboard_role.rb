# frozen_string_literal: true

# Which dashboard a user gets, and the payloads for the roles that do not get
# the full money dashboard.
#
# The tenant's catalogue still decides the SUBJECT of the page (pipeline on a
# CRM tenant, money everywhere else — see DashboardHelper); the role decides
# how much of it a user is shown:
#
#   owner            developer / super admin — everything, profit included
#   admin            the full dashboard without profit and the expense
#                    breakdown (where salaries are)
#   system_operator  the platform: companies, subscriptions, users
#   staff            today's counter work: the owner's today cards (sales,
#                    purchases, expenses, paid / received, payable /
#                    receivable), today's sales, stock to reorder
#   salesman         their own sales, their own customers, their follow-ups
#   editor           the catalogue: products and stock
#   team_member      their own follow-ups
#   visitor          read-only counts, no amounts
#
# CRM tenants map these onto four layouts instead (DashboardCrm
# #crm_dashboard_role), apart from system_operator, whose dashboard is the
# platform whichever tenant they are signed into.
module DashboardRole
  extend ActiveSupport::Concern

  included do
    helper_method :dashboard_role, :dashboard_shows_profit?, :dashboard_shows_money_cards? if respond_to?(:helper_method)
  end

  # Most-privileged first. roles_mask can hold several roles, and a user who is
  # both admin and staff runs the business, so gets the admin dashboard.
  #
  # has_role?(:super_admin), not super_admin?: the latter is also true for
  # system_operator, who has a dashboard of their own.
  DASHBOARD_ROLE_ORDER = [
    [:owner,           ->(u) { u.developer? || u.has_role?(:super_admin) }],
    [:admin,           ->(u) { u.admin? }],
    [:system_operator, ->(u) { u.system_operator? }],
    [:staff,           ->(u) { u.staff? }],
    [:salesman,        ->(u) { u.salesman? }],
    [:editor,          ->(u) { u.editor? }],
    [:team_member,     ->(u) { u.team_member? }],
    [:visitor,         ->(u) { u.visitor? }]
  ].freeze

  # The roles answered by DashboardRole#role_dashboard_payload instead of the
  # full money dashboard. owner and admin are not here: they ARE that page.
  ROLE_DASHBOARDS = %i[system_operator staff salesman editor team_member visitor].freeze

  # Rows in each list panel.
  ROLE_LIST_LIMIT = 8

  # A user with no role at all gets the least the page can show, not the most.
  def dashboard_role
    return @dashboard_role if defined?(@dashboard_role)

    @dashboard_role =
      (current_user && DASHBOARD_ROLE_ORDER.find { |_, test| test.call(current_user) }&.first) || :visitor
  end

  def dashboard_shows_profit?
    dashboard_role == :owner
  end

  # Today KPI / paid–received strips. Staff and other roles still respect the
  # per-user "Show accounts" flag; owners and admins always see them on the
  # money dashboard — the financial overview already shows amounts for them.
  def dashboard_shows_money_cards?
    return false unless current_user

    %i[owner admin].include?(dashboard_role) || current_user.show_accounts?
  end

  def role_dashboard?
    ROLE_DASHBOARDS.include?(dashboard_role)
  end

  private

  def role_dashboard_payload
    send("#{dashboard_role}_dashboard_payload")
  end

  # --- staff ----------------------------------------------------------------

  # The counts behind the staff page's fallback cards (a user without "Show
  # accounts") and its lists. The money cards' figures come from
  # DashboardController#load_today_cards, as on the owner's dashboard.
  def staff_dashboard_payload
    {
      sales_today:          Sale.where(kind: 'Sale', created_at: Time.current.all_day).count,
      sales_yesterday:      Sale.where(kind: 'Sale', created_at: 1.day.ago.all_day).count,
      purchases_today:      Purchase.where(kind: 'Purchase', created_at: Time.current.all_day).count,
      purchases_yesterday:  Purchase.where(kind: 'Purchase', created_at: 1.day.ago.all_day).count,
      awaiting_confirmation: Payment.excluding_bill_accounts.where(confirmable: nil).count,
      recent_sales:         recent_sale_rows(Sale.where(kind: 'Sale', created_at: Time.current.all_day)),
      stock:                stock_alert_payload
    }
  end

  # --- salesman -------------------------------------------------------------

  # "Mine" is Sale#user_name, which VoucherPersistence stamps with the creator's
  # name — the same column the sales lists filter "by user" on, so these
  # figures agree with the list the cards link to.
  def salesman_dashboard_payload
    mine  = Sale.where(kind: 'Sale', user_name: current_user.name)
    today = mine.where(created_at: Time.current.all_day)
    month = mine.where(created_at: Time.current.all_month)

    {
      today:        { total: today.sum(:total_bill).to_f, count: today.count },
      month:        { total: month.sum(:total_bill).to_f, count: month.count },
      customers:    month.distinct.count(:sys_user_id),
      top_customers: top_customer_rows(month),
      recent_sales: recent_sale_rows(mine, amounts: true),
      follow_ups:   crm_follow_up_payload,
      agenda:       crm_agenda_payload
    }
  end

  # --- editor ---------------------------------------------------------------

  def editor_dashboard_payload
    # No "out of stock" count: services and plots sit at stock 0 by design, so
    # it would count most of some catalogues. The reorder-level alert below is
    # the stock figure that means something.
    {
      products:         Product.count,
      added_this_month: Product.where(created_at: Time.current.all_month).count,
      categories:       ProductCategory.count,
      recently_updated: Product.order(updated_at: :desc).limit(ROLE_LIST_LIMIT)
                               .pluck(:id, :title, :code, :stock, :updated_at)
                               .map { |id, title, code, stock, at| { id: id, title: title, code: code, stock: stock, updated_at: at } },
      stock:           stock_alert_payload
    }
  end

  # --- team member ----------------------------------------------------------

  # Follow-ups are the only work this app assigns to a person, so they are the
  # team member's task list. Scoped like the follow-ups page
  # (User#visible_team_member_ids), so a lead of a team sees the team's.
  def team_member_dashboard_payload
    {
      follow_ups:     crm_follow_up_payload,
      completed_week: crm_visible_follow_ups.where(is_complete: true, updated_at: 7.days.ago..).count,
      agenda:         crm_agenda_payload
    }
  end

  # --- visitor --------------------------------------------------------------

  # Counts only, by design: a visitor is shown what the business holds, never
  # what it earns or owes.
  def visitor_dashboard_payload
    {
      products:        Product.count,
      contacts:        SysUser.where(for_crms: [false, nil]).count,
      sales_today:     Sale.where(kind: 'Sale', created_at: Time.current.all_day).count,
      sales_month:     Sale.where(kind: 'Sale', created_at: Time.current.all_month).count,
      purchases_month: Purchase.where(kind: 'Purchase', created_at: Time.current.all_month).count
    }
  end

  # --- system operator ------------------------------------------------------

  # The platform rather than the tenant: every company, its subscription and
  # its users. Read-only — SystemOperator::SubscriptionsController#index is the
  # page that creates a missing subscription row, not the dashboard.
  def system_operator_dashboard_payload
    owners        = User.where('roles_mask & ? > 0', User.mask_for(:super_admin))
                        .where.not(company_type: [nil, ''])
    companies     = owners.distinct.pluck(:company_type)
    owner_names   = owners.pluck(:company_type, :name).group_by(&:first)
                          .transform_values { |rows| rows.map(&:last).compact_blank.uniq.join(', ') }
    subscriptions = Subscription.where(company_type: companies).index_by(&:company_type)
    users         = User.where(company_type: companies).group(:company_type).count

    soon = Date.current..7.days.from_now.to_date
    rows = companies.map do |type|
      sub = subscriptions[type]
      {
        company_type: type,
        owner:        owner_names[type],
        users:        users[type].to_i,
        subscription: sub,
        live:         sub.nil? || sub.active_now?,
        expiring:     sub&.active? && sub.expires_on.present? && soon.cover?(sub.expires_on)
      }
    end

    {
      companies: rows.size,
      users:     users.values.sum,
      lapsed:    rows.reject { |r| r[:live] },
      expiring:  rows.select { |r| r[:expiring] }.sort_by { |r| r[:subscription].expires_on },
      outstanding: SubscriptionPayment.outstanding.where(subscription_id: subscriptions.values.map(&:id))
                                      .sum('amount - amount_paid').to_f,
      by_users:  rows.sort_by { |r| -r[:users] }.first(ROLE_LIST_LIMIT)
    }
  end

  # --- shared ---------------------------------------------------------------

  # Products at or under their reorder level. Only products with a level set
  # count: minimum is 0 on most catalogues, and "0 left of a minimum of 0"
  # would list every service and plot as a stock alert.
  #
  # The stock is the branches' the dashboard reads (BranchReadScope).
  def stock_alert_payload
    stock = Current.read_branch_ids ? BranchStock.stock_sql(Product, Current.read_branch_ids) : 'stock'
    low = Product.where("minimum > 0 AND #{stock} <= minimum")

    {
      count: low.count,
      rows:  low.order(Arel.sql("#{stock} - minimum")).limit(ROLE_LIST_LIMIT)
                .pluck(:id, :title, :code, Arel.sql(stock), :minimum)
                .map { |id, title, code, stock, min| { id: id, title: title, code: code, stock: stock, minimum: min } }
    }
  end

  def recent_sale_rows(scope, amounts: false)
    # The invoice is named by its voucher code ("SI-0001") as everywhere else,
    # then its bill no., then its id for a sale from before the prefix.
    code  = scope.klass.column_names.include?('code') ? :code : Arel.sql('NULL')
    sales = scope.order(created_at: :desc).limit(ROLE_LIST_LIMIT)
                 .pluck(:id, code, :bill_no, :sys_user_id, :user_name, :total_bill, :created_at)
    names = SysUser.where(id: sales.map { |row| row[3] }.compact.uniq).pluck(:id, :name).to_h

    sales.map do |id, voucher_code, bill_no, sys_user_id, user_name, total, at|
      { id: id, bill_no: voucher_code.presence || bill_no.presence || id, customer: names[sys_user_id],
        by: user_name, total: (total.to_f if amounts), at: at }
    end
  end

  def top_customer_rows(scope)
    totals = scope.where.not(sys_user_id: nil).group(:sys_user_id)
                  .order(Arel.sql('SUM(total_bill) DESC')).limit(5)
                  .pluck(:sys_user_id, Arel.sql('SUM(total_bill)'), Arel.sql('COUNT(*)'))
    names = SysUser.where(id: totals.map(&:first)).pluck(:id, :name).to_h

    totals.map { |id, total, count| { name: names[id] || "Customer ##{id}", total: total.to_f, count: count } }
  end
end
