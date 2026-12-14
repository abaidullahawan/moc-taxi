# frozen_string_literal: true

class V2::Zerobase::TeamMembersController < ApplicationController
  include PdfCsvGeneralMethod
  include CrmHelper
  include V2::Concerns::LeadsDashboardStats
  include CrmDashboardHelper

  helper V2::Zerobase::LeadHelper
  helper CrmDashboardHelper

  helper_method :team_member_filtered_tab_url, :can_remove_team_member?, :can_manage_team_members?

  before_action :check_access
  before_action :check_team_access
  before_action :index_search_data, only: %i[crm_data follow_ups]
  before_action :set_team_member, only: [:show]
  before_action :set_basic_data, only: [:index]
  before_action :set_per_page_pagination, only: [:index]
  before_action :set_team_members_index_collections, only: [:index]

  def index
    assign_team_members_index!

    render 'v2/zerobase/team_members/index'
  end

  def show
    subordinate_ids = @member.all_team_member_ids & current_user.visible_team_member_ids
    @subordinate_team_members = User.where(id: subordinate_ids).includes(:manager).order(:name)
    @subordinate_performances = @subordinate_team_members.each_with_object({}) do |u, h|
      h[u.id] = lead_staff_performance_for(u.id)
    end

    load_team_member_stats([@member.id] + subordinate_ids)
    @show_dash_cards = member_lead_dashboard_cards(@member, @perf)

    render 'v2/zerobase/team_members/show'
  end

  # POST /v2/:ns/team_members
  # params[:user_ids]   - people to put on the team
  # params[:manager_id] - who they report to
  # Both must be in the viewer's company; anyone already reporting to someone
  # else is moved.
  def create
    unless can_manage_team_members?
      redirect_back fallback_location: v2_team_members_path_fallback, alert: 'Only a super admin or developer can add team members.'
      return
    end

    user_ids = params[:user_ids].is_a?(Array) ? params[:user_ids] : params[:user_ids].to_s.split(',')
    user_ids = user_ids.map(&:to_i) & current_user.visible_team_member_ids
    manager = find_assignable_manager

    if user_ids.empty?
      redirect_back fallback_location: v2_team_members_path_fallback, alert: 'Please select at least one team member.'
      return
    end

    unless manager
      redirect_back fallback_location: v2_team_members_path_fallback, alert: 'Please choose who they report to.'
      return
    end

    members = User.where(id: user_ids).to_a
    looped, members = members.partition { |m| m.reporting_loop_with?(manager) }
    members.each { |m| m.update_attribute(:manager_id, manager.id) }

    message = "#{members.size} team member(s) now report to #{manager.name}."
    if looped.any?
      message += " Skipped #{looped.map(&:name).to_sentence}: #{manager.name} already reports to them."
    end
    flash_key = members.any? ? :notice : :alert
    redirect_back fallback_location: v2_team_members_path_fallback, flash_key => message
  end

  # PATCH /v2/:ns/team_members/:id
  # Changes who one member reports to; a blank manager_id takes them off any team.
  def update
    member = User.find_by(id: params[:id])

    unless can_manage_team_members? && member && current_user.visible_team_member_ids.include?(member.id)
      redirect_back fallback_location: v2_team_members_path_fallback, alert: 'Access denied.'
      return
    end

    if params[:manager_id].blank?
      member.update_attribute(:manager_id, nil)
      redirect_back fallback_location: v2_team_members_path_fallback, notice: "#{member.name} no longer reports to anyone."
      return
    end

    manager = find_assignable_manager
    if manager.nil?
      redirect_back fallback_location: v2_team_members_path_fallback, alert: 'Please choose who they report to.'
    elsif member.reporting_loop_with?(manager)
      redirect_back fallback_location: v2_team_members_path_fallback,
                    alert: "#{member.name} can't report to #{manager.name}: #{manager.name} already reports to them."
    else
      member.update_attribute(:manager_id, manager.id)
      redirect_back fallback_location: v2_team_members_path_fallback, notice: "#{member.name} now reports to #{manager.name}."
    end
  end

  # DELETE /v2/:ns/team_members/:id
  # Removes the manager/team relationship (sets manager_id to nil)
  def destroy
    member = User.find_by(id: params[:id])

    unless member && can_remove_team_member?(member)
      redirect_back fallback_location: v2_team_members_path_fallback, alert: 'Access denied.'
      return
    end

    member.update_attribute(:manager_id, nil)
    redirect_back fallback_location: v2_team_members_path_fallback, notice: 'Team member removed successfully.'
  end

  # GET /v2/:ns/team_members/crm_data
  def crm_data
    @team_member = User.find(params[:team_member_id]) if params[:team_member_id].present?

    if @team_member && current_user.visible_team_member_ids.include?(@team_member.id)
      @q = SysUser.where(for_crms: [true, false], credit_status: @team_member.id).ransack(params[:q])
    else
      team_member_ids = current_user.visible_team_member_ids
      @q = SysUser.where(for_crms: [true, false], credit_status: team_member_ids).ransack(params[:q])
    end

    @q.sorts = 'created_at desc' if @q.sorts.empty?
    @custom_pagination = params[:limit].presence || 25
    if @pos_setting&.custom_pagination.present? && @pos_setting.custom_pagination['sys_users'].present?
      @custom_pagination = @pos_setting.custom_pagination['sys_users']
    end
    @sys_users = @q.result.page(params[:page]).per(@custom_pagination)

    export_file if params[:export_data].present?
    download_crm_csv_file if params[:csv].present?
    download_crm_pdf_file if params[:pdf].present?
    download_associated_pdf if params[:pdf_associated_data].present?
    send_email_file if params[:email].present?
    crm_charts_team_members

    render 'team_members/crm_data'
  end

  # GET /v2/:ns/team_members/follow_ups
  def follow_ups
    @team_member = User.find(params[:team_member_id]) if params[:team_member_id].present?

    if @team_member && current_user.visible_team_member_ids.include?(@team_member.id)
      @q = FollowUp.includes(:assigned_user).where(assigned_to_id: @team_member.id).order('id desc').ransack(params[:q])
    else
      team_member_ids = current_user.visible_team_member_ids
      @q = FollowUp.includes(:assigned_user).where(assigned_to_id: team_member_ids).order('id desc').ransack(params[:q])
    end

    @follow_ups = @q.result.page(params[:page])
    @options_for_select = SysUser.all
    @staff = Staff.all
    @follow_up_count = FollowUp.where(created_at: Time.current.all_day, assigned_to_id: current_user.visible_team_member_ids).count
    @total_follow_ups = FollowUp.where(assigned_to_id: current_user.visible_team_member_ids).count

    render 'team_members/follow_ups'
  end

  def team_member_filtered_tab_url(tab_key)
    query = params.to_unsafe_h.symbolize_keys.slice(:limit, :tab, :q).compact
    query[:page] = 1
    if tab_key.to_s == 'search'
      query.delete(:tab)
    else
      query[:tab] = tab_key.to_s
    end
    v2_route("v2_#{@pos_setting_sys_type_downcase}_team_members_path", query)
  end

  private

  def set_basic_data
    @table_name = 'team_members'
    @object_name = 'team_member'
    @model_name = 'User'
  end

  def set_team_members_index_collections
    vid = current_user.visible_team_member_ids
    manager_ids = User.where(manager_id: vid).distinct.pluck(:manager_id).compact
    @managers_for_filter = User.where(id: manager_ids).order(:name)
    @team_member_manager_ids = manager_ids
  end

  def assign_team_members_index!
    visible_ids = current_user.visible_team_member_ids
    base_scope = User.where(id: visible_ids).includes(:manager)
    base_scope = apply_team_member_tab_scope(base_scope, visible_ids)

    q_hash =
      if params[:q].present?
        params[:q].respond_to?(:to_unsafe_h) ? params[:q].to_unsafe_h : params[:q].to_h
      else
        {}
      end
    @q = base_scope.ransack(q_hash)
    @q.sorts = 'name asc' if @q.sorts.empty?
    result = @q.result(distinct: true)
    @model_listing = result.page(params[:page]).per(@custom_pagination)
    @model_listing_total = result.count
    @model_listing_all_total = User.where(id: visible_ids).count

    @team_member_tab_counts = team_member_tab_counts(visible_ids)

    @member_performances = @model_listing.map { |m| [m.id, lead_staff_performance_for(m.id)] }.to_h

    @csv_templates = CsvTemplate.where(table_name: @table_name)
    @pdf_templates = PdfTemplate.where(table_name: @table_name)
    @reports = Report.where(report_model: @table_name)

    @deleted_total = 0

    @team_members_for_filter = User.where(id: visible_ids).order(:name)

    load_available_users if can_manage_team_members?
  end

  def apply_team_member_tab_scope(rel, visible_ids)
    mids = @team_member_manager_ids || User.where(manager_id: visible_ids).distinct.pluck(:manager_id).compact
    case params[:tab].to_s
    when 'managers'
      mids.any? ? rel.where(id: mids) : rel.none
    when 'staff'
      mids.any? ? rel.where.not(id: mids) : rel
    else
      rel
    end
  end

  def team_member_tab_counts(visible_ids)
    base = User.where(id: visible_ids)
    mids = User.where(manager_id: visible_ids).distinct.pluck(:manager_id).compact
    {
      all: base.count,
      managers: mids.any? ? base.where(id: mids).count : 0,
      staff: mids.any? ? base.where.not(id: mids).count : base.count
    }
  end

  # Taking someone off a team is the same decision as choosing who they report
  # to, so it has the same gate.
  def can_remove_team_member?(member)
    can_manage_team_members? && member.manager_id.present? &&
      current_user.visible_team_member_ids.include?(member.id)
  end

  def find_assignable_manager
    id = params[:manager_id].to_i
    return nil unless current_user.visible_team_member_ids.include?(id)

    User.find_by(id: id)
  end

  def v2_team_members_path_fallback
    v2_route("v2_#{@pos_setting_sys_type_downcase}_team_members_path")
  end

  def set_team_member
    @member = User.find_by(id: params[:id])
    unless @member && current_user.visible_team_member_ids.include?(@member.id)
      redirect_to v2_team_members_path_fallback, alert: 'Access denied.'
      return
    end

    @perf = lead_staff_performance_for(@member.id)
  end

  # KPIs aligned with CRM Staff Performance, scoped to v2 Lead.assigned_to_id (see LeadsDashboardStats).
  def lead_staff_performance_for(user_id)
    base = Lead.where(assigned_to_id: user_id)
    total = base.count
    closed = count_leads_match_deal_slug(base, 'closed')
    dead = count_leads_match_deal_slug(base, 'dead')
    active_leads = [total - closed - dead, 0].max
    deal_leads = count_leads_match_deal_slug(base, 'in process')
    {
      total_assigned: total,
      active_leads: active_leads,
      deal_leads: deal_leads,
      closed_deals: closed,
      performance: performance_indicator(closed, total)
    }
  end

  # Tile row on member show: drill-down to v2 leads with Ransack + assigned_to scope.
  def member_lead_dashboard_cards(member, perf)
    aid = member.id
    base = { 'assigned_to_id_eq' => aid }
    closed_ls = LeadStatus.find_by('LOWER(title) = ?', 'closed')
    in_process_ls = LeadStatus.find_by('LOWER(title) = ?', 'in process')

    closed_q =
      if closed_ls
        base.merge('lead_status_id_eq' => closed_ls.id)
      else
        base.merge('cms_data_cont' => 'closed')
      end
    in_q =
      if in_process_ls
        base.merge('lead_status_id_eq' => in_process_ls.id)
      else
        base.merge('cms_data_cont' => 'in process')
      end

    [
      {
        primary_label: 'Total assigned',
        hint: 'V2 leads',
        quoted: false,
        count: perf[:total_assigned],
        theme: 'all',
        icon: 'fa-users',
        filter_q: base
      },
      {
        primary_label: 'Active leads',
        hint: 'Not closed or dead',
        quoted: false,
        count: perf[:active_leads],
        theme: 'today',
        icon: 'fa-bolt',
        filter_q: base
      },
      {
        primary_label: 'Deal leads',
        hint: 'In process',
        quoted: false,
        count: perf[:deal_leads],
        theme: 'future',
        icon: 'fa-tasks',
        filter_q: in_q
      },
      {
        primary_label: 'Closed deals',
        hint: 'Won / closed',
        quoted: false,
        count: perf[:closed_deals],
        theme: 'past',
        icon: 'fa-lock',
        filter_q: closed_q
      }
    ]
  end

  def load_team_member_stats(member_ids)
    beginning = Time.zone.now.beginning_of_day
    ending = Time.zone.now.end_of_day

    @lead_counts = Lead.where(assigned_to_id: member_ids).group(:assigned_to_id).count
    @follow_up_total_counts = FollowUp.where(assigned_to_id: member_ids).group(:assigned_to_id).count
    @follow_up_past_counts = FollowUp.where(assigned_to_id: member_ids)
                                      .where.not(date: nil)
                                      .where('follow_ups.date < ?', beginning)
                                      .group(:assigned_to_id)
                                      .count
    @follow_up_today_counts = FollowUp.where(assigned_to_id: member_ids)
                                         .where(date: beginning..ending)
                                         .group(:assigned_to_id)
                                         .count
    @follow_up_future_counts = FollowUp.where(assigned_to_id: member_ids)
                                          .where.not(date: nil)
                                          .where('follow_ups.date > ?', ending)
                                          .group(:assigned_to_id)
                                          .count
  end

  def check_team_access
    # developer? is included alongside super_admin?: platform staff already pass
    # every other gate in the app (see ApplicationController#check_subscription)
    # and hold full user_permissions, so being bounced to /crms here was the one
    # inconsistency left.
    unless current_user&.has_team_members? || current_user&.admin? || current_user&.super_admin? ||
          current_user&.staff? || current_user&.salesman? || current_user&.developer?
      redirect_to crms_path, alert: 'You do not have access to team member data.'
    end
  end

  # Only a super admin or developer decides who is on a team and who they
  # report to.
  def can_manage_team_members?
    current_user.super_admin? || current_user.developer?
  end

  # Everyone in the company can be put on a team or be the person reported to.
  def load_available_users
    @available_users = User.where(id: current_user.visible_team_member_ids).order(:name)
  end

  def index_search_data
    @options_for_select = SysUser.all
    created_by_ids = current_user.created_by_ids_list_to_view
    @all_agents = User.where('company_type=? or created_by_id=?', current_user.company_type, created_by_ids).pluck(:name, :id)
    @all_user = SysUser.where(for_crms: [true, nil])
    @all_plot_sizes = SysUser.pluck(:ntn).uniq
    @user_types = UserType.all
    @user_groups = UserGroup.all
    @total_followups = FollowUp.where(followable_type: 'SysUser').group(:followable_id).count
    @follow_up_count = FollowUp.where(created_at: Time.current.all_day).count
    @pos_setting = PosSetting.last
    @project_name = get_setting('project_name')
    @client_type = get_setting('client_type')
    @client_status = get_setting('client_status')
    @category = get_setting('category')
    @deal_stat = get_setting('deal_status')
    @source = get_setting('source')
    created_by_ids = current_user.created_by_ids_list_to_view
    @users = User.where('company_type=? or created_by_id=?', current_user.company_type, created_by_ids)
  end

  def download_crm_csv_file
    @sys_user = params[:export].present? ? SysUser.all : @q.result
    header_for_csv = %w[Name Agent_name Project_Name Category Client_Status Plot_size Short_Details Created_at]
    data_for_csv = get_data_for_crm_csv
    generate_csv(data_for_csv, header_for_csv, 'CRM')
  end

  def download_crm_pdf_file
    @sys_users = @q.result
    sorted_data
    generate_pdf(@sorted_data.as_json, 'CRM', 'pdf.html', 'A4', false, 'crms/index.pdf.erb')
  end

  def download_associated_pdf
    @sys_users = @q.result
    generate_pdf(@sys_users, 'CRM', 'pdf.html', 'A4', false, 'crms/crm_associated_data.pdf.erb')
  end

  def send_email_file
    EmailJob.perform_later(@q.result.as_json, 'crms/index.pdf.erb', params[:email_value],
                           params[:email_choice], params[:subject], params[:body],
                           current_user, 'crms')
    flash[:notice] = if params[:email_value].present?
                       "Email has been sent to #{params[:email_value]}"
                     else
                       "Email has been sent to #{current_user.email}"
                     end
    redirect_to v2_route("crm_data_v2_#{@pos_setting_sys_type_downcase}_team_members_path")
  end

  def export_file
    @sys_user = SysUser.all
    header_for_csv = %w[id number name agent_id plot_size short_details project_name client_type client_status
                        category deal_status source]
    data_for_csv = get_data_for_crm_export
    generate_csv(data_for_csv, header_for_csv, 'CRM')
  end

  def get_setting(setting_name)
    @pos_setting&.extra_settings&.dig(setting_name)&.map(&:downcase) || []
  end

  def crm_charts_team_members
    team_member_ids = current_user.visible_team_member_ids
    team_member_ids = [params[:team_member_id]] if params[:team_member_id].present?

    @total_agent_count = SysUser.where(credit_status: team_member_ids).group(:credit_status).count.except(0, nil).sort.to_h
    agent_ids = @total_agent_count.keys
    @agent_name = User.where(id: agent_ids).pluck(:name).map { |a| a.gsub(' ', '-') }
    @agent_count = @total_agent_count.values

    @client_count = SysUser.where(credit_status: team_member_ids).group("cms_data->'$.client_type'").count.except(nil, '', '""')
    @ct_name = @client_count.keys.map { |a| a.gsub(' ', '-') }
    @ct_type = @client_count.values

    @deal_status_count = SysUser.where(for_crms: [true, false], credit_status: team_member_ids).group("cms_data->'$.deal_status'").count.except(nil, '', '""')
    @deal_status = @deal_status_count.keys.map { |a| a.gsub(' ', '-') }
    @deal_count = @deal_status_count.values

    @category_count = SysUser.where(credit_status: team_member_ids).group("cms_data->'$.category'").count.except(nil, '', '""')
    @ctg_name = @category_count.keys.map { |a| a.gsub(' ', '-') }
    @ctg_count = @category_count.values

    @project_count = SysUser.where(credit_status: team_member_ids).group("cms_data->'$.project_name'").count.except(nil, '', '""')
    @prg_name = @project_count.keys.map { |a| a.gsub(' ', '-') }
    @prg_count = @project_count.values

    @in_process_count = 0
    @closed_count = 0
    @dead_count = 0
    @deal_status_count.each do |a|
      if a.first.include?('dead')
        @dead_count = a[1]
      elsif a.first.include?('closed')
        @closed_count = a[1]
      elsif a.first.include?('process')
        @in_process_count = a[1]
      end
    end
  end
end


