# frozen_string_literal: true

# Whether a user's company subscription lets them in. Shared by
# ApplicationController#check_subscription (every request) and the QR sign-in
# claim, which has to refuse before it creates a session rather than after.
#
# Returns nil when access is allowed, :monthly when the central monthly
# Subscription blocks it, :yearly when the tenant's legacy expiry_date does.
module SubscriptionGate
  module_function

  def block_reason(user, pos_setting)
    return nil if user.nil?

    # Platform staff manage subscriptions and must never be locked out.
    return nil if user.developer? || user.system_operator?

    # The central monthly Subscription governs access ONLY once the operator has
    # explicitly acted on it — deactivated it, or set a validity window via
    # activate/renew/edit. A freshly auto-provisioned row (active, no end date)
    # is inert, so tenants still on the legacy yearly expiry_date behave exactly
    # as before.
    subscription = Subscription.find_by(company_type: user.superAdmin&.company_type)
    central_governs = subscription && (subscription.inactive? || subscription.expires_on.present?)

    if central_governs
      subscription.active_now? ? nil : :monthly
    elsif pos_setting&.expiry_date&.past?
      :yearly
    end
  end
end
