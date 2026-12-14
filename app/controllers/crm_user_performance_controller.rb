# frozen_string_literal: true

# CRM User Performance (/user-performance): the full CRM picture for one person,
# or for several picked together — KPIs against target and team, activity,
# pipeline, follow-up discipline, speed to lead, calls and recent work.
#
# Figures come from V2::Analytics::CrmUserPerformancePayload. Who may be looked
# at is CrmTeamVisibility's roster, the same rule as Team Performance and the
# Dangerous Zone; the period picker is CrmPeriodFilter, the same as Team
# Performance, so links between the pages keep their filter.
#
# The selection is ?users[]=1&users[]=2 (the picker); ?user=1 still works for a
# single person. Ids outside the roster are dropped, never trusted.
class CrmUserPerformanceController < ApplicationController
  include CrmTeamVisibility
  include CrmPeriodFilter

  def show
    @period = crm_period_param
    @range  = team_range(@period)
    @roster = team_roster
    # Anyone may see their own figures, even with no CRM history yet (the
    # admin-tier roster only lists people who have some).
    @roster = { current_user.id => current_user.name.presence || "User ##{current_user.id}" }.merge(@roster) unless @roster.key?(current_user.id)

    requested = Array(params[:users]).presence || Array(params[:user])
    @members = requested.map(&:to_i).uniq.select { |id| @roster.key?(id) }
    @members = [default_member] if @members.empty?
    # @member is the single person (nil for a group); the shared Team partials
    # build their drill-down links from @member / @members.
    @member = @members.one? ? @members.first : nil
    @users  = User.where(id: @members).index_by(&:id).values_at(*@members).compact

    @perf = V2::Analytics::CrmUserPerformancePayload.call(user_ids: @members, roster: @roster, range: @range)

    render 'crm_user_performance/show'
  end

  private

  # Your own page when you hold CRM work; otherwise the first person on the
  # team, so an admin who sells nothing lands on someone with figures.
  def default_member
    own_work = Lead.where(assigned_to_id: current_user.id).exists? ||
               FollowUp.where(assigned_to_id: current_user.id).exists?
    return current_user.id if own_work || @roster.size == 1

    @roster.keys.find { |id| id != current_user.id } || current_user.id
  end

  # How the page names its subject in sentences: a first name, or the group.
  def cup_subject
    return 'the selection' unless @member

    @roster[@member].to_s.split.first.presence || 'this person'
  end
  helper_method :cup_subject

  # The current filter, for links off this page to the Team tab and the
  # Dangerous Zone: one person as member=, a group as members[].
  def cup_team_params(overrides = {})
    base = { period: @period }
    if @period == 'custom'
      base[:from] = @range.first.iso8601
      base[:to]   = @range.last.iso8601
    end
    if @member then base[:member] = @member
    else base[:members] = @members
    end
    base.merge(overrides).compact
  end
  helper_method :cup_team_params
end
