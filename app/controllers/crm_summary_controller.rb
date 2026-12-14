# frozen_string_literal: true

# CRM Summary at /crm-summary.
#
# The page IS the CRM dashboard: same payload (DashboardCrm#crm_dashboard_payload,
# same cache key, so the two cannot disagree) and the same dashboard/crm body.
# It exists as its own route so the sidebar's Summary entry works on every
# tenant, including ones whose home dashboard is the POS catalogue.
class CrmSummaryController < ApplicationController
  include V2::Concerns::LeadsDashboardStats
  include DashboardCrm
  include CrmTeamVisibility
  include CrmPeriodFilter
  include SummaryPdf

  # The page's one date range (hero picker). Every lead panel reports on the
  # leads taken inside it; see DashboardCrm#crm_dashboard_payload.
  def analytics
    @range = V2::Analytics::SummaryRange.from_params(params, earliest: -> { Lead.minimum(:created_at) })
    @crm = crm_dashboard_payload(range: @range)
    return render_crm_pdf if summary_pdf?

    render 'crm_summary/analytics_tab'
  end

  # The old Reports tab was folded into the dashboard body. Kept as a redirect
  # so bookmarked /crm-summary/reports links still land somewhere.
  def reports
    redirect_to crm_summary_analytics_path
  end

  # The period presets live in CrmPeriodFilter, shared with User Performance;
  # views still read them as CrmSummaryController::PERIODS.
  PERIODS = CrmPeriodFilter::PERIODS

  # Team Performance tab. Every filter is a query param and every figure is
  # computed here — the page never swaps numbers client-side.
  def team
    load_team_filter
    @team = team_payload.call

    render 'crm_summary/team_tab'
  end

  # Drill-down behind a Team Performance KPI card: the rows that make up that
  # card's figure, for the same period and member. Listed from the payload's
  # own #scope, so the count here always equals the card.
  #
  # Deliberately not a link into /leads, /follow_ups or /call_logs: those
  # listings apply their own visibility (follow-ups go by team membership, so
  # the developer login sees only its own), and a card reading 15 that opens an
  # empty list is worse than no link at all.
  def team_records
    kpi = params[:kpi].to_s.to_sym
    unless V2::Analytics::CrmTeamPerformancePayload::PERSON_COLUMN.key?(kpi)
      return redirect_to(crm_summary_team_path, alert: 'Unknown KPI.')
    end
    if kpi == :crm_minutes && !CrmTimeLog.available?
      return redirect_to(crm_summary_team_path, alert: 'CRM time is not tracked on this company yet.')
    end

    load_team_filter
    @kpi   = kpi
    rel    = team_payload.scope(kpi)
    @total = rel.count

    rel = case kpi
          when :dialled, :connected, :qualified_calls
            rel.includes(:user, :lead).order(called_at: :desc)
          when :visit_set, :visit_done
            rel.includes(:assigned_user, :task_type, :followable).order(date: :desc)
          when :crm_minutes
            rel.includes(:user).order(date: :desc, seconds: :desc)
          else
            rel.includes(:assigned_user, :lead_status, :lead_source, :contact).order(created_at: :desc)
          end
    @records = rel.page(params[:page]).per(50)

    render 'crm_summary/team_records'
  end

  def targets
    return redirect_to(crm_summary_team_path, alert: 'You cannot set targets.') unless can_set_crm_targets?
    return redirect_to(crm_summary_team_path, alert: 'Targets are not set up on this company yet.') unless CrmTarget.available?

    @month  = target_month
    @roster = team_roster
    rows    = CrmTarget.where(month: @month, user_id: target_owner_ids)
    @values = rows.each_with_object(Hash.new { |h, k| h[k] = {} }) do |r, h|
      h[r.user_id || 'team'][r.kpi] = r.value
    end

    render 'crm_summary/targets'
  end

  # Blank clears a target; anything else is saved. Only the owners this viewer
  # may set (see target_owner_ids) are read from the params, so a manager
  # cannot post a target for someone outside their team.
  def save_targets
    return redirect_to(crm_summary_team_path, alert: 'You cannot set targets.') unless can_set_crm_targets?

    month  = target_month
    posted = params.fetch(:targets, {})

    CrmTarget.transaction do
      target_owner_ids.each do |uid|
        values = posted[uid.nil? ? 'team' : uid.to_s]
        next unless values.respond_to?(:[])

        CrmTarget::KPIS.each_key do |kpi|
          raw = values[kpi]
          next if raw.nil?

          row = CrmTarget.find_or_initialize_by(month: month, kpi: kpi, user_id: uid)
          if raw.to_s.strip.empty?
            row.destroy if row.persisted?
          else
            row.update!(value: [raw.to_d, 0].max)
          end
        end
      end
    end

    redirect_to crm_summary_targets_path(month: month.strftime('%Y-%m')), notice: "Targets for #{month.strftime('%B %Y')} saved."
  rescue ActiveRecord::RecordInvalid, ArgumentError => e
    redirect_to crm_summary_targets_path(month: month&.strftime('%Y-%m')), alert: "Targets not saved: #{e.message}"
  end

  # Stage mapping: which of this company's deal statuses and task types count
  # as Sale, Token, Visit, Dead and New in the CRM performance figures (Team
  # Performance, User Performance, the daily performance email). See
  # CrmStageMap. Admin tier only: it changes every member's figures.
  def stages
    return redirect_to(crm_summary_team_path, alert: 'Only admins can change the stage mapping.') unless team_admin_tier?

    @stage_map = CrmStageMap.new(PosSetting.last)
    render 'crm_summary/stages'
  end

  # params[:map] = { role => [ids] }. A role with nothing ticked is saved as
  # "none" (its KPIs are hidden); "Use automatic matching" clears the mapping.
  def save_stages
    return redirect_to(crm_summary_team_path, alert: 'Only admins can change the stage mapping.') unless team_admin_tier?

    setting = PosSetting.last
    return redirect_to(crm_summary_stages_path, alert: 'This company has no settings record yet.') unless setting

    if params[:reset].present?
      CrmStageMap.reset!(setting)
      notice = 'Stage mapping reset: stages are matched by their usual names again.'
    else
      posted = params.fetch(:map, {}).permit!.to_h
      CrmStageMap.save!(setting, posted)
      notice = 'Stage mapping saved. The performance figures now use it.'
    end
    redirect_to crm_summary_stages_path, notice: notice
  rescue ActiveRecord::RecordInvalid => e
    redirect_to crm_summary_stages_path, alert: "Stage mapping not saved: #{e.message}"
  end

  # Lead Response: which leads were handed from one agent to the next because
  # nobody answered, who misses leads, and what is waiting right now. See
  # LeadResponsePayload. Admin tier only, like the stage mapping.
  def lead_response
    return redirect_to(crm_summary_team_path, alert: 'Only admins can see lead response.') unless team_admin_tier?

    @routing = LeadRoutingSettings.current
    @available = LeadAssignment.available?
    return render('crm_summary/lead_response') unless @available

    load_team_filter
    @payload = V2::Analytics::LeadResponsePayload.new(range: @range, member: @member, view: params[:view],
                                                      settings: @routing)
    @lead_page = Kaminari.paginate_array(@payload.lead_ids).page(params[:page]).per(25)
    @timelines = @payload.timelines(@lead_page.to_a)
    render 'crm_summary/lead_response'
  end

  # Lead routing settings (LeadRoutingSettings): the response time, office
  # hours, how many people to try and the fallback pool.
  def lead_routing
    return redirect_to(crm_summary_team_path, alert: 'Only admins can change lead routing.') unless team_admin_tier?

    @routing = LeadRoutingSettings.current
    @available = LeadAssignment.available?
    @pools = Pool.order(:name).to_a
    project_ids = Lead.where.not(lead_project_id: nil).distinct.pluck(:lead_project_id)
    pooled = Pool.active.where.not(lead_project_id: nil).pluck(:lead_project_id)
    @unpooled_projects = LeadProject.where(id: project_ids - pooled).order(:title).pluck(:title)
    @project_count = LeadProject.where(id: project_ids).count
    render 'crm_summary/lead_routing'
  end

  def save_lead_routing
    return redirect_to(crm_summary_team_path, alert: 'Only admins can change lead routing.') unless team_admin_tier?

    setting = PosSetting.last
    return redirect_to(crm_summary_lead_routing_path, alert: 'This company has no settings record yet.') unless setting
    unless LeadAssignment.available?
      return redirect_to(crm_summary_lead_routing_path, alert: 'Lead routing is not set up on this company yet (migration pending).')
    end

    routing = LeadRoutingSettings.new(setting)
    was_enabled = routing.enabled?
    saved = routing.update!(params.fetch(:routing, {}).permit(:enabled, :timeout_minutes, :max_attempts, :office_start,
                                                                :office_end, :only_new_stage, :fallback_pool_id,
                                                                office_days: []))
    # Switching off stops every running clock: those leads stay where they are.
    LeadAssignment.waiting.timed.update_all(due_at: nil, updated_at: Time.current) unless saved['enabled']
    LeadRoutingJob.track(NewLeadAlertJob.tenant_for_database(Lead.connection_db_config.database), saved['enabled'])

    notice = if saved['enabled'] && !was_enabled
               "Lead routing is on. Leads assigned from now on must be answered within #{saved['timeout_minutes']} office minutes."
             elsif saved['enabled'] then 'Lead routing settings saved. New hand-offs use them.'
             else 'Lead routing is off. Leads stay with whoever has them.'
             end
    redirect_to crm_summary_lead_routing_path, notice: notice
  rescue ArgumentError, ActiveRecord::RecordInvalid => e
    redirect_to crm_summary_lead_routing_path, alert: "Not saved: #{e.message}"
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

  private

  # The dashboard's figures, for the same range and the same lead visibility
  # (SummaryPdf). Counts of leads and follow-ups, so no currency anywhere.
  def render_crm_pdf
    c = @crm
    funnel = c[:funnel]
    fu = c[:follow_ups]
    intake = c[:intake] || {}
    # The trend follows the range's buckets; named in full for paper.
    trend_labels = pdf_bucket_labels(@range)
    count_rows = ->(rows, total) { Array(rows).map { |r| [r[:title], pdf_count(r[:count]), pdf_share(r[:count], total)] } }

    render_summary_pdf(
      title: 'CRM Summary',
      period: @range.label,
      kpis: [
        { label: 'New leads', value: pdf_count(intake[:current]), note: pdf_vs(intake[:current], intake[:previous], @range) },
        { label: 'Closed', value: pdf_count(funnel[:closed]), note: "#{pdf_pct(funnel[:conversion])} conversion" },
        { label: 'Working', value: pdf_count(funnel[:working]), note: "#{pdf_count(funnel[:lost])} lost" },
        { label: 'Open follow-ups', value: pdf_count(fu[:open]), note: "#{pdf_count(fu[:overdue])} overdue, #{pdf_count(fu[:due_today])} due today" },
        { label: 'Assigned within an hour', value: pdf_pct(c.dig(:routing, :within_hour_pct)),
          note: "#{pdf_count(c.dig(:routing, :unassigned))} unassigned" }
      ],
      sections: [
        { title: 'Pipeline by stage', columns: %w[Stage Leads Share], align: %i[left right right],
          rows: count_rows.call(funnel[:rows], funnel[:total]), foot: ['Total', pdf_count(funnel[:total]), ''],
          empty: 'No leads in this period.' },
        { title: 'Lead sources', columns: %w[Source Leads Share], align: %i[left right right],
          rows: count_rows.call(c.dig(:sources, :rows), c.dig(:sources, :total)), empty: 'No leads in this period.' },
        { title: 'Projects', columns: %w[Project Leads Share], align: %i[left right right],
          rows: count_rows.call(c.dig(:projects, :rows), c.dig(:projects, :total)), empty: 'No leads in this period.' },
        { title: 'Source yield', note: "Closed leads per source, for sources with at least #{c.dig(:source_yield, :min_leads)} leads.",
          columns: %w[Source Leads Closed Rate], align: %i[left right right right],
          rows: Array(c.dig(:source_yield, :rows)).map { |r| [r[:title], pdf_count(r[:total]), pdf_count(r[:closed]), pdf_pct(r[:rate])] },
          empty: 'No source has enough leads to rate.' },
        { title: 'Lead temperature', columns: %w[Temperature Leads Share], align: %i[left right right],
          rows: count_rows.call(c.dig(:temperature, :rows), c.dig(:temperature, :total)) +
                (c.dig(:temperature, :ungraded).to_i.positive? ? [['Not graded', pdf_count(c.dig(:temperature, :ungraded)), pdf_share(c.dig(:temperature, :ungraded), c.dig(:temperature, :total))]] : []),
          empty: 'No leads in this period.' },
        { title: 'Agents', columns: ['Agent', 'Leads', 'Open follow-ups', 'Overdue'], align: %i[left right right right],
          rows: Array(c.dig(:agents, :rows)).map { |r| [r[:name], pdf_count(r[:leads]), pdf_count(r[:open]), pdf_count(r[:overdue])] },
          empty: 'No leads in this period.' },
        { title: 'Time to assign', columns: %w[Within Leads Share], align: %i[left right right],
          rows: Array(c.dig(:routing, :rows)).map { |r| [r[:title], pdf_count(r[:count]), pdf_pct(r[:share])] },
          empty: 'No assigned leads in this period.' },
        { title: 'Follow-up workload by task type', note: 'Open follow-ups, as of today.',
          columns: ['Task type', 'Open', 'Share'], align: %i[left right right],
          rows: count_rows.call(c.dig(:workload, :task_types), c.dig(:workload, :total)), empty: 'No open follow-ups.' },
        { title: 'Lead intake by period', columns: %w[Period Leads], align: %i[left right],
          rows: Array(c[:trend]).each_with_index.map { |r, i| [trend_labels[i] || r[:label], pdf_count(r[:count])] } }
      ]
    )
  end

  # Period, range, roster and picked member from the query string — shared by
  # the tab and its drill-downs so both read the filter the same way.
  def load_team_filter
    @period = crm_period_param
    @range  = team_range(@period)
    @roster = team_roster
    @member = params[:member].to_i
    @member = nil unless @roster.key?(@member)
    # A hand-picked group (members[]), as User Performance links here with.
    @members = Array(params[:members]).map(&:to_i).uniq.select { |id| @roster.key?(id) }
    @members = [] if @member
  end

  def team_payload
    V2::Analytics::CrmTeamPerformancePayload.new(
      roster: if @member then @roster.slice(@member)
              elsif @members.any? then @roster.slice(*@members)
              else @roster
              end,
      range: @range,
      team_targets: team_admin_tier? && @member.nil? && @members.empty?
    )
  end

  # team_admin_tier?, team_roster and can_set_crm_targets? come from
  # CrmTeamVisibility.

  # nil is the tenant-wide team row, which only the admin tier may set: a
  # manager's team target is the sum of their members', or two managers would
  # overwrite one shared row.
  def target_owner_ids
    ids = team_roster.keys
    team_admin_tier? ? [nil] + ids : ids
  end

  def target_month
    Date.strptime(params[:month].to_s, '%Y-%m')
  rescue ArgumentError
    Date.current.beginning_of_month
  end
end
