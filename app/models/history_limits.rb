# frozen_string_literal: true

# How far back each user may see sales, purchases, their returns, damage /
# settlements and orders: set by the company's super admin on
# /history_limits (and on a user's edit form), kept under one key of
# PosSetting#extra_settings, as Restaurant::Settings keeps its own. pos_settings
# is one row per tenant database, so every company has its own limits and no
# column has to land on every tenant first.
#
#   "history_limits": {
#     "roles": { "admin": 24, "staff": 12 },   # months; missing or 0 = no limit
#     "users": { "17": 6, "23": 0 }            # months; missing = the role's,
#   }                                          # 0 = no limit whatever the role
#
# Developers, super admins and system operators always see everything, as they
# may always use every branch (BranchAccess#all_branch_access?).
#
# The limit only narrows what a user is shown (HistoryAccess, HistoryReadScope):
# stock, serials, return limits and balances are always worked out from every
# document.
class HistoryLimits
  KEY = 'history_limits'

  # The roles a limit can be set for (User.roles order).
  ROLES = %w[admin staff salesman editor visitor team_member].freeze

  # The documents a limit hides (headers, then their lines): what the
  # activity log leaves out for a limited user (HistoryAccess#within_history_logs).
  DOCUMENT_MODELS = %w[
    Sale Purchase SaleReturn PurchaseReturn Settlement SaleOrder PurchaseOrder
    SaleItem PurchaseItem SaleReturnItem PurchaseReturnItem SettlementItem SaleOrderItem PurchaseOrderItem
  ].freeze

  # Months => label. 0 is "No limit".
  CHOICES = {
    0 => 'No limit',
    1 => '1 month',
    3 => '3 months',
    6 => '6 months',
    12 => '1 year',
    24 => '2 years',
    36 => '3 years',
    60 => '5 years'
  }.freeze

  def self.for(pos_setting = PosSetting.first)
    new(pos_setting)
  end

  # Whether +user+ is never limited.
  def self.exempt?(user)
    user.nil? || user.developer? || user.super_admin?
  end

  # Whether +user+ may set limits (the /history_limits page, the users form).
  def self.manager?(user)
    user.present? && (user.developer? || user.super_admin?)
  end

  def self.label(months)
    CHOICES.fetch(months.to_i, "#{months.to_i} months")
  end

  # A submitted value: one of CHOICES' months, or nil for anything else.
  def self.months_param(value)
    return nil if value.blank?

    months = Integer(value.to_s, exception: false)
    months if months && CHOICES.key?(months)
  end

  attr_reader :pos_setting

  def initialize(pos_setting)
    @pos_setting = pos_setting
  end

  def raw
    value = pos_setting&.extra_settings.try(:[], KEY)
    value.is_a?(Hash) ? value : {}
  end

  # { 'admin' => 24, ... } with only the limited roles.
  def role_months
    roles = raw['roles'].is_a?(Hash) ? raw['roles'] : {}
    ROLES.each_with_object({}) do |role, out|
      months = self.class.months_param(roles[role])
      out[role] = months if months&.positive?
    end
  end

  # { 17 => 6, 23 => 0 }: the per-user overrides, 0 included.
  def user_months
    users = raw['users'].is_a?(Hash) ? raw['users'] : {}
    users.each_with_object({}) do |(id, value), out|
      months = self.class.months_param(value)
      out[id.to_i] = months unless months.nil? || id.to_i.zero?
    end
  end

  # The user's own override (0 = no limit), or nil when they follow their role.
  def override_for(user)
    user && user_months[user.id]
  end

  # The role limit a user follows (months), nil = no limit. A user holding
  # several roles gets the most generous: no limit if any role has none.
  def role_months_for(user)
    return nil if user.nil?

    limits = Array(user.roles).map { |role| role_months[role.to_s] }
    return nil if limits.empty? || limits.any?(&:nil?)

    limits.max
  end

  # Months +user+ may see back (nil = everything).
  def months_for(user)
    return nil if self.class.exempt?(user)

    months = override_for(user)
    months = role_months_for(user) if months.nil?
    months&.positive? ? months : nil
  end

  # The earliest time +user+ may see (start of that day), nil = everything.
  def floor_for(user, now: Time.current)
    months = months_for(user)
    months && (now - months.months).beginning_of_day
  end

  def any?
    role_months.any? || user_months.any? { |_, months| months.positive? }
  end

  # Writes the limits back, leaving the other extra_settings keys alone.
  # roles: { 'staff' => '12', ... }; users: { '17' => '6', '23' => '' } -- a
  # blank user value follows the role and is dropped.
  def update!(roles:, users:)
    pos_setting.update!(extra_settings: extra_with(value_for(roles: roles, users: users)))
  end

  # One user's override: months (0 = no limit) or nil to follow the role.
  def update_user!(user_id, months)
    users = user_months.transform_keys(&:to_s)
    months = self.class.months_param(months)
    months.nil? ? users.delete(user_id.to_s) : users[user_id.to_s] = months
    update!(roles: role_months, users: users)
  end

  private

  def value_for(roles:, users:)
    roles = (roles || {}).to_h.transform_keys(&:to_s)
    users = (users || {}).to_h.transform_keys(&:to_s)
    {
      'roles' => ROLES.each_with_object({}) do |role, out|
        months = self.class.months_param(roles[role])
        out[role] = months if months&.positive?
      end,
      'users' => users.each_with_object({}) do |(id, value), out|
        months = self.class.months_param(value)
        out[id.to_i.to_s] = months unless months.nil? || id.to_i.zero?
      end
    }
  end

  def extra_with(value)
    extra = pos_setting.extra_settings.is_a?(Hash) ? pos_setting.extra_settings : {}
    extra.merge(KEY => value)
  end
end
