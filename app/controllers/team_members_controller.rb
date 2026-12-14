# frozen_string_literal: true

class TeamMembersController < ApplicationController
  before_action :check_access
  before_action :check_team_access
  before_action :index_search_data, only: [:index, :crm_data, :follow_ups]
  before_action :set_team_member, only: [:show_crm, :show_follow_ups]
  include PdfCsvGeneralMethod
  include CrmHelper

  require 'tempfile'
  require 'csv'

  def index
    @team_members = current_user.all_team_members
    @team_member_ids = current_user.all_team_member_ids
    load_available_users
    calculate_team_member_counts
  end

  def add_team_members
    unless current_user.super_admin? || current_user.developer?
      render json: { status: 'error', message: 'Only a super admin or developer can add team members.' }, status: :forbidden
      return
    end

    if params[:user_ids].blank? || params[:user_ids].empty?
      render json: { status: 'error', message: 'Please select at least one user.' }, status: :unprocessable_entity
      return
    end

    begin
      user_ids = params[:user_ids].is_a?(Array) ? params[:user_ids] : params[:user_ids].split(',')
      user_ids = user_ids.map(&:to_i).reject { |id| id == current_user.id }
      
      if user_ids.empty?
        render json: { status: 'error', message: 'No valid users selected.' }, status: :unprocessable_entity
        return
      end

      # Get users that are not already team members and not the current user
      existing_team_member_ids = current_user.team_member_ids
      users_to_add = User.where(id: user_ids)
                        .where.not(id: [current_user.id] + existing_team_member_ids)
      
      if users_to_add.empty?
        render json: { status: 'error', message: 'Selected users are already team members or invalid.' }, status: :unprocessable_entity
        return
      end

      updated_count = users_to_add.update_all(manager_id: current_user.id)
      
      render json: { 
        status: 'ok', 
        message: "#{updated_count} team member(s) successfully added.",
        updated_count: updated_count
      }
    rescue StandardError => e
      Rails.logger.error("Add team members failed: #{e.class} - #{e.message}")
      render json: { status: 'error', message: "An error occurred while adding team members: #{e.message}" }, status: :internal_server_error
    end
  end

  def crm_data
    @team_member = User.find(params[:team_member_id]) if params[:team_member_id].present?
    
    if @team_member && current_user.all_team_members.include?(@team_member)
      @q = SysUser.where(for_crms: [true, false], credit_status: @team_member.id).ransack(params[:q])
    else
      # Show all team members' CRM data
      team_member_ids = current_user.team_member_ids
      @q = SysUser.where(for_crms: [true, false], credit_status: team_member_ids).ransack(params[:q])
    end
    
    @q.sorts = 'created_at desc' if @q.sorts.empty?
    @custom_pagination = params[:limit].present? ? params[:limit] : 25
    @custom_pagination = @pos_setting.custom_pagination['sys_users'] if @pos_setting&.custom_pagination.present? && @pos_setting&.custom_pagination['sys_users'].present?
    @sys_users = @q.result.page(params[:page]).per(@custom_pagination)
    
    export_file if params[:export_data].present?
    download_crm_csv_file if params[:csv].present?
    download_crm_pdf_file if params[:pdf].present?
    download_associated_pdf if params[:pdf_associated_data].present?
    send_email_file if params[:email].present?
    crm_charts_team_members
  end

  def follow_ups
    @team_member = User.find(params[:team_member_id]) if params[:team_member_id].present?
    
    if @team_member && current_user.all_team_members.include?(@team_member)
      @q = FollowUp.includes(:assigned_user).where(assigned_to_id: @team_member.id).order('id desc').ransack(params[:q])
    else
      # Show all team members' follow-ups
      team_member_ids = current_user.team_member_ids
      @q = FollowUp.includes(:assigned_user).where(assigned_to_id: team_member_ids).order('id desc').ransack(params[:q])
    end
    
    @follow_ups = @q.result.page(params[:page])
    @options_for_select = SysUser.all
    @staff = Staff.all
    @follow_up_count = FollowUp.where(created_at: Time.current.all_day, assigned_to_id: current_user.team_member_ids).count
    @total_follow_ups = FollowUp.where(assigned_to_id: current_user.team_member_ids).count
  end

  private

  def check_team_access
    # Allow access if user has team members OR is admin/super_admin (so they can
    # add team members). developer? is included for the same reason as in
    # V2::Zerobase::TeamMembersController — platform staff hold full permissions
    # and pass every other gate, so being bounced to /crms here was inconsistent.
    unless current_user&.has_team_members? || current_user&.admin? || current_user&.super_admin? ||
           current_user&.staff? || current_user&.developer?
      redirect_to crms_path, alert: 'You do not have access to team member data.'
    end
  end

  def load_available_users
    created_by_ids = current_user.created_by_ids_list_to_view
    # Get users that can be added as team members (exclude current user and existing team members)
    existing_team_member_ids = current_user.team_member_ids
    @available_users = User.where('company_type=? or created_by_id=?', current_user.superAdmin.company_type, current_user.superAdmin.created_by_ids_list_to_view)
                          .where.not(id: [current_user.id] + existing_team_member_ids)
                          .where.not(id: current_user.superAdmin)
                          .order(:name)
  end

  def calculate_team_member_counts
    @team_member_counts = {}
    @team_members.each do |member|
      crm_leads_count = SysUser.where(credit_status: member.id, for_crms: [true, false]).count
      follow_ups_count = FollowUp.where(assigned_to_id: member.id).count
      @team_member_counts[member.id] = {
        crm_leads: crm_leads_count,
        follow_ups: follow_ups_count
      }
    end
  end
  

  def set_team_member
    @team_member = User.find(params[:team_member_id])
    unless current_user.all_team_members.include?(@team_member)
      redirect_to team_members_path, alert: 'Access denied.'
    end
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
    redirect_to crm_data_team_members_path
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
    puts "----------------TEAM MEMBER CRM CHARTS---------------------------------"
    puts "current_user: #{current_user.inspect}"
    puts "current_user.super_admin?: #{current_user.super_admin?}"
    puts "current_user.admin?: #{current_user.admin?}"
    puts "current_user.staff?: #{current_user.staff?}"
    puts "current_user.salesman?: #{current_user.salesman?}"
    puts "-------------------------------------------------"
    team_member_ids = current_user.all_team_member_ids
    if params[:team_member_id].present?
      team_member_ids = [params[:team_member_id]]
    end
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
