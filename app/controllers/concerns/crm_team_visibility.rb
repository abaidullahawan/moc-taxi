# frozen_string_literal: true

# Whose CRM work a viewer may see on the team-level CRM pages (CRM Summary's
# Team Performance tab and ICU), and the member picker those pages share.
#
#   admin tier (super admin, admin, developer): the whole company
#   everyone else: their own team, User#visible_team_member_ids — the rule the
#   follow-ups listing already uses
module CrmTeamVisibility
  extend ActiveSupport::Concern

  included do
    helper_method :team_admin_tier?, :can_set_crm_targets? if respond_to?(:helper_method)
  end

  private

  # Same three roles LeadsDashboardStats grants Lead.all. developer? must stay
  # in the list or the dev login sees an empty team.
  def team_admin_tier?
    current_user.super_admin? || current_user.admin? || current_user.developer?
  end

  # Who may open the monthly KPI targets page (CrmSummaryController#targets).
  def can_set_crm_targets?
    team_admin_tier? || current_user.has_team_members?
  end

  # { user_id => display name } of the people this viewer may see.
  def team_roster
    @team_roster ||= team_admin_tier? ? CrmTeamVisibility.company_roster : CrmTeamVisibility.roster_names(current_user.visible_team_member_ids)
  end

  # The admin tier's roster, for the connected company: everyone who has ever
  # held a lead, logged a call, had a follow-up, recorded CRM time or been
  # given a target — so an agent who did nothing this month still shows, as a
  # row of zeros, rather than vanishing. Also the daily user performance
  # email's roster (UserPerformanceDigest), which has no viewer.
  def self.company_roster
    ids = Lead.where.not(assigned_to_id: nil).distinct.pluck(:assigned_to_id)
    ids |= CallLog.where.not(user_id: nil).distinct.pluck(:user_id)
    ids |= FollowUp.where.not(assigned_to_id: nil).distinct.pluck(:assigned_to_id)
    ids |= CrmTarget.where.not(user_id: nil).distinct.pluck(:user_id) if CrmTarget.available?
    ids |= CrmTimeLog.distinct.pluck(:user_id) if CrmTimeLog.available?
    roster_names(ids)
  end

  def self.roster_names(ids)
    pairs = User.where(id: ids).order(:name).pluck(:id, :name)
    # Two agents with one name would be indistinguishable in the member
    # picker and the tables, so the duplicates carry their id.
    dupes = pairs.map(&:last).tally.select { |_, n| n > 1 }.keys
    pairs.to_h { |id, name| [id, dupes.include?(name) ? "#{name} (##{id})" : (name.presence || "User ##{id}")] }
  end
end
