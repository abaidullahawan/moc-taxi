# frozen_string_literal: true

class V2::Zerobase::CrmSummaryController < ApplicationController
  include V2::Concerns::LeadsDashboardStats

  def index
    render 'v2/zerobase/crm_summary/index'
  end

  def calendar_month
    render json: V2::Analytics::CrmSummaryCalendarMonthPayload.call(
      lead_scope: get_leads_scope_for_role,
      request_params: params
    )
  end

  def calendar_day
    render json: V2::Analytics::CrmSummaryCalendarDayPayload.call(
      lead_scope: get_leads_scope_for_role,
      request_params: params
    )
  end

  def comparison
    render json: V2::Analytics::CrmSummaryComparisonPayload.call(
      lead_scope: get_leads_scope_for_role,
      request_params: params
    )
  end

  def dashboard
    render json: V2::Analytics::CrmSummaryDashboardPayload.call(
      lead_scope: get_leads_scope_for_role
    )
  end

  def today_followups
    render json: V2::Analytics::CrmSummaryTodayFollowupsPayload.call(
      lead_scope: get_leads_scope_for_role
    )
  end
end
