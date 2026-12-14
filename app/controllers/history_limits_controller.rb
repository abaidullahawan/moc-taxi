# frozen_string_literal: true

# /history_limits: how far back each role, and any one user, may see sales,
# purchases, their returns, damage / settlements and orders (HistoryLimits).
# The company's super admin sets it (developers and system operators may too);
# they themselves always see everything. Kept in this company's PosSetting, so
# each company has its own limits.
class HistoryLimitsController < ApplicationController
  before_action :require_history_manager

  def edit
    @limits = HistoryLimits.for(@pos_setting)
    @users = history_limit_users
  end

  def update
    limits = HistoryLimits.for(@pos_setting)
    allowed = history_limit_users.map { |user| user.id.to_s }
    users = params.fetch(:users, {}).permit!.to_h.slice(*allowed)
    # Users not on this page (another company's, or one who became a super
    # admin) keep what they had.
    kept = limits.user_months.transform_keys(&:to_s).except(*allowed)
    limits.update!(roles: params.fetch(:roles, {}).permit!.to_h, users: kept.merge(users))
    redirect_to edit_history_limits_path, notice: 'History limits saved.'
  rescue ActiveRecord::RecordInvalid => e
    redirect_to edit_history_limits_path, alert: e.record.errors.full_messages.to_sentence
  end

  private

  def require_history_manager
    return if HistoryLimits.manager?(current_user) && @pos_setting

    redirect_to dashboard_path, alert: 'Only the super admin can set history limits.'
  end

  # The company's users a limit can apply to: not the ones who always see
  # everything (BranchesController#branch_user_choices' list).
  def history_limit_users
    @history_limit_users ||= User.where(id: current_user.company_member_ids).order(:name)
                                 .reject { |user| HistoryLimits.exempt?(user) }
  end
end
