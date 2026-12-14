# Which leads an API user may see, shared by the lead and follow-up endpoints.
# Same rule as the web leads list (LeadsDashboardStats#get_leads_scope_for_role):
# the admin tier sees every lead, staff and salesmen only their own, and any
# other role has no lead access at all.
#
# Include after ApiTokenAuthenticatable; it reads @current_api_user.
module ApiLeadAccess
  extend ActiveSupport::Concern

  private

  def admin_tier?
    user = @current_api_user
    user.super_admin? || user.admin? || user.developer?
  end

  def lead_scope
    admin_tier? ? Lead.all : Lead.where(assigned_to_id: @current_api_user.id)
  end

  def require_lead_access!
    return if admin_tier? || @current_api_user.staff? || @current_api_user.salesman?

    render json: { message: 'This account has no access to leads.' }, status: :forbidden
  end
end
