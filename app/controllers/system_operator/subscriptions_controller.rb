# frozen_string_literal: true

# Monthly subscription management — restricted to the System Operator role.
#
# Lists every tenant company (one row per company_type) and lets the operator
# activate/deactivate it and set/renew its monthly validity window. Deactivating
# (or letting the window lapse) blocks that company's users from logging in via
# ApplicationController#check_subscription.
class SystemOperator::SubscriptionsController < ApplicationController
  include TenantCompanyDatabase

  before_action :require_system_operator
  before_action :set_subscription, only: %i[show edit update activate deactivate renew]
  before_action :load_yearly_hosting_expiry, only: %i[show edit update]

  # GET /system_operator/subscriptions
  def index
    owners = company_owners

    # company_type => "Owner A, Owner B" (for display)
    @owner_names = owners.group_by(&:company_type)
                         .transform_values { |users| users.map(&:name).reject(&:blank?).uniq.join(', ') }

    # Make sure every known tenant has a row so it shows up (defaults to active,
    # so simply listing a company never locks it out).
    @owner_names.keys.each { |company_type| Subscription.find_or_create_by(company_type: company_type) }

    all = Subscription.where(company_type: @owner_names.keys).order(:company_type).to_a

    # Tab filtering + search happen server-side (the tabs and search are plain
    # links/GET form). Counts reflect the unfiltered, unsearched set.
    @filter = %w[all active inactive dues].include?(params[:filter]) ? params[:filter] : 'all'
    @q      = Array.wrap(params[:q]).map { |v| v.to_s.strip }.reject(&:blank?)
    @per    = (params[:limit].presence || 100).to_i
    @company_options = all.map do |s|
      owner = @owner_names[s.company_type].presence
      label = owner.present? ? "#{s.company_type} \u{27F6} #{owner}" : s.company_type.to_s
      [label, s.company_type]
    end

    @all_count      = all.size
    @active_count   = all.count(&:active_now?)
    @inactive_count = @all_count - @active_count
    @dues_count     = all.count { |s| s.outstanding_total.to_f.positive? }

    filtered =
      case @filter
      when 'active'   then all.select(&:active_now?)
      when 'inactive' then all.reject(&:active_now?)
      when 'dues'     then all.select { |s| s.outstanding_total.to_f.positive? }
      else all
      end

    if @q.present?
      selected = @q.map(&:downcase)
      filtered = filtered.select { |s| selected.include?(s.company_type.to_s.downcase) }
    end

    # Column sorting (mirrors the v2 sortable table headers).
    @sort = %w[company owner status plan expires outstanding].include?(params[:sort]) ? params[:sort] : nil
    @dir  = params[:dir] == 'asc' ? 'asc' : 'desc'
    if @sort
      filtered = filtered.sort_by { |s| subscription_sort_key(s, @sort) }
      filtered = filtered.reverse if @dir == 'desc'
    end

    @subscriptions = Kaminari.paginate_array(filtered).page(params[:page]).per(@per)
  end

  # GET /system_operator/subscriptions/:id — tenant subscription detail
  def show
    owners = User.where("roles_mask & ? > 0", User.mask_for(:super_admin)).where(company_type: @subscription.company_type)
    @owner = owners.pluck(:name).reject(&:blank?).uniq.join(', ').presence
    @recent_payments = @subscription.subscription_payments.order(period: :desc).limit(8)
  end

  # GET /system_operator/subscriptions/:id/edit
  def edit; end

  # PATCH/PUT /system_operator/subscriptions/:id
  def update
    unless @subscription.update(subscription_params)
      return render :edit, status: :unprocessable_entity
    end

    unless persist_yearly_hosting_expiry!
      return render :edit, status: :unprocessable_entity
    end

    redirect_to system_operator_subscriptions_path,
                notice: "Subscription and hosting expiry for #{@subscription.company_type} updated."
  end

  # PATCH /system_operator/subscriptions/:id/activate
  def activate
    @subscription.status = :active
    if @subscription.expires_on.blank? || @subscription.expires_on < Date.current
      @subscription.expires_on = 1.month.from_now.to_date
    end
    @subscription.started_on ||= Date.current
    @subscription.save!
    redirect_to system_operator_subscriptions_path,
                notice: "Subscription for #{@subscription.company_type} activated (valid until #{@subscription.expires_on})."
  end

  # PATCH /system_operator/subscriptions/:id/deactivate
  def deactivate
    @subscription.update!(status: :inactive)
    redirect_to system_operator_subscriptions_path,
                notice: "Subscription for #{@subscription.company_type} deactivated. That company can no longer log in."
  end

  # PATCH /system_operator/subscriptions/:id/renew
  # Extends access by a month and records that month as DUE (extending on credit),
  # so the tenant owes for it until the operator marks it paid in the ledger.
  def renew
    @subscription.renew_one_month!
    bill = @subscription.record_due_for_current_period!
    notice = "Subscription for #{@subscription.company_type} renewed until #{@subscription.expires_on.strftime('%d %b %Y')}."
    notice += " #{bill.month_label} (#{helpers.number_with_delimiter(bill.balance)}) is now due." if bill && !bill.paid?
    redirect_to system_operator_subscriptions_path, notice: notice
  end

  private

  # Only the System Operator may manage subscriptions.
  def require_system_operator
    return if current_user&.system_operator? || current_user&.developer?

    redirect_to root_path, alert: 'You are not authorized to manage subscriptions.'
  end

  def set_subscription
    @subscription = Subscription.find(params[:id])
  end

  # Comparable sort key per column (nils sort last; statuses ordered active→expired→inactive).
  def subscription_sort_key(sub, key)
    case key
    when 'owner'       then @owner_names[sub.company_type].to_s.downcase
    when 'status'      then sub.active_now? ? 0 : (sub.inactive? ? 2 : 1)
    when 'plan'        then sub.plan.to_s.downcase
    when 'expires'     then sub.expires_on || Date.new(9999, 12, 31)
    when 'outstanding' then sub.outstanding_total.to_f
    else sub.company_type.to_s.downcase
    end
  end

  # The super-admin owner of each tenant company carries that company's
  # company_type; one (or more) per company.
  def company_owners
    User.where("roles_mask & ? > 0", User.mask_for(:super_admin))
        .where.not(company_type: [nil, ''])
        .order(:company_type)
  end

  def subscription_params
    params.require(:subscription).permit(:plan, :amount, :started_on, :expires_on, :notes, :status)
  end

  # Legacy yearly licence (pos_settings.expiry_date in the tenant DB).
  def load_yearly_hosting_expiry
    @yearly_expires_on = nil
    @yearly_load_error = nil
    company = @subscription.company_type.to_s
    return unless tenant_database_configured?(company)

    with_company_database(company) do
      dates = PosSetting.where.not(expiry_date: nil).pluck(:expiry_date).map(&:to_date).uniq
      @yearly_expires_on = dates.max
    end
  rescue StandardError => e
    @yearly_load_error = e.message
  end

  def persist_yearly_hosting_expiry!
    @yearly_save_error = nil
    return true unless params.key?(:yearly_expires_on)

    company = @subscription.company_type.to_s
    unless tenant_database_configured?(company)
      @yearly_save_error = "No database configured for company \"#{company}\"."
      return false
    end

    expiry = parse_yearly_expires_on(params[:yearly_expires_on])
    saved = false
    with_company_database(company) do
      settings = PosSetting.all.to_a
      if settings.empty?
        @yearly_save_error = 'No POS settings record exists in this company database.'
      else
        settings.each { |ps| ps.update!(expiry_date: expiry) }
        saved = true
      end
    end
    return false unless saved

    @yearly_expires_on = expiry&.to_date
    true
  rescue ArgumentError
    @yearly_save_error = 'Yearly expires on is not a valid date.'
    false
  rescue StandardError => e
    @yearly_save_error = e.message
    false
  end

  def tenant_database_configured?(company)
    Rails.configuration.database_configuration.key?("#{Rails.env}_#{company}")
  end

  def parse_yearly_expires_on(value)
    return nil if value.blank?

    Date.parse(value.to_s).in_time_zone.end_of_day
  end
end
