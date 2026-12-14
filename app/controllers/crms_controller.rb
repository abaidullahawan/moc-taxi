# frozen_string_literal: true

# CRM Controller
class CrmsController < ApplicationController
  before_action :check_access
  before_action :index_search_data
  before_action :set_sys_user, only: %i[show edit update destroy]
  before_action :new_edit_data, only: %i[show update_deal_status new edit create index dashboard filter_leads unassigned_leads]
  before_action :check_dashboard_access, only: [:dashboard]
  include PdfCsvGeneralMethod
  include CrmHelper
  include CrmDashboardHelper

  require 'tempfile'
  require 'csv'
  # GET /crms
  # GET /crms.json
  def index
    if current_user&.extra_settings.try(:[], 'show_all_crm_users').present?
      @q = SysUser.where(for_crms: [true, false]).ransack(params[:q])
    else
      @q = SysUser.where(for_crms: [true, false], credit_status: current_user&.id).ransack(params[:q])
    end

    @q.sorts = 'created_at desc' if @q.sorts.empty?
    @options_for_select = SysUser.all
    @custom_pagination = params[:limit].present? ? params[:limit] : 25
    @custom_pagination = @pos_setting.custom_pagination['sys_users'] if @pos_setting&.custom_pagination.present? && @pos_setting&.custom_pagination['sys_users'].present?
    @sys_users = @q.result.page(params[:page]).per(@custom_pagination)
    export_file if params[:export_data].present?
    download_crm_csv_file if params[:csv].present?
    download_crm_pdf_file if params[:pdf].present?
    download_associated_pdf if params[:pdf_associated_data].present?
    send_email_file if params[:email].present?
    crm_charts_crms
    
    
    if current_user.developer?
      render 'index_superadmin'
    elsif current_user.super_admin?
      render 'index_superadmin'
    elsif current_user.admin?
      render 'index_admin'
    elsif current_user.staff?
      render 'index_staff'
    elsif current_user.salesman?
      render 'index_staff'
    end
  end

  def new
    @sys_user = SysUser.new
    @raw_products = RawProduct.all
    @sys_user.build_contact
    @sys_user.notes.build
    @sys_user.follow_ups.build
  end

  def edit; end

  def show 
    respond_to do |format|
      format.html
    end
  end

  # POST /crms
  # POST /crms.json
  def create
    @sys_user = SysUser.new(sys_user_params)

    respond_to do |format|
      if @sys_user.save
        format.html { redirect_to get_request_referrer, notice: 'CRM user was successfully created.' }
        format.json { render :show, status: :created, location: @sys_user }
      else
        format.html { redirect_to get_request_referrer, alert: @sys_user.errors.full_messages[0] }
        format.json { render json: @sys_user.errors, status: :unprocessable_entity }
      end
    end
  end

  # PATCH/PUT /crms/1
  # PATCH/PUT /crms/1.json
  def update
    params_hash = sys_user_params.to_h
    # Merge cms_data if it comes as nested parameters
    if params[:sys_user] && params[:sys_user][:cms_data].is_a?(ActionController::Parameters)
      existing_cms_data = @sys_user.cms_data || {}
      new_cms_data = params[:sys_user][:cms_data].to_unsafe_h
      params_hash[:cms_data] = existing_cms_data.merge(new_cms_data)
    end
    
    respond_to do |format|
      if @sys_user.update(params_hash)
        format.html { redirect_to get_request_referrer, notice: 'CRM user was successfully updated.' }
        format.json { render :show, status: :ok, location: @sys_user }
        format.js
      else
        format.html { redirect_to get_request_referrer, alert: @sys_user.errors.full_messages[0] }
        format.json { render json: @sys_user.errors, status: :unprocessable_entity }
        format.js { render json: { status: 'error', message: @sys_user.errors.full_messages.join(', ') }, status: :unprocessable_entity }
      end
    end
  end

  def destroy
    @sys_user.destroy!
    respond_to do |format|
      format.html { redirect_to crms_path, notice: 'CRM user was successfully Deleted.' }
      format.json { render :show, status: :ok, location: @sys_user }
    end
  end

  def update_deal_status
    # request.format = :js unless request.format == :json
    @deal_stat = get_setting('deal_status')
    @sys_user = SysUser.find(params[:id])
    deal_status = params[:deal_status]
    cms_data = @sys_user.cms_data || {}
    cms_data['deal_status'] = deal_status
    puts "----------------UPDATE DEAL STATUS---------------------------------"
    puts "deal_status: #{deal_status}"
    puts "cms_data: #{cms_data}"
    puts "-------------------------------------------------"
    if @sys_user.update(cms_data: cms_data)
      respond_to do |format|
        format.js
        format.html { redirect_to request.referrer, notice: 'Deal status updated successfully.' }
        format.json { render json: { status: 'success', message: 'Deal status updated successfully' } }
      end
    else
      respond_to do |format|
        format.js
        format.html { redirect_to request.referrer, alert: @sys_user.errors.full_messages.join(', ') }
        format.json { render json: { status: 'error', message: @sys_user.errors.full_messages.join(', ') }, status: :unprocessable_entity }
      end
    end
  end

  def update_client_status
    # request.format = :js unless request.format == :json
    @client_stat = get_setting('client_status')
    @sys_user = SysUser.find(params[:id])
    client_status = params[:client_status]
    cms_data = @sys_user.cms_data || {}
    cms_data['client_status'] = client_status
    puts "----------------UPDATE CLIENT STATUS---------------------------------"
    puts "client_status: #{client_status}"
    puts "cms_data: #{cms_data}"
    puts "-------------------------------------------------"
    if @sys_user.update(cms_data: cms_data)
      respond_to do |format|
        format.js
        format.html { redirect_to request.referrer, notice: 'Client status updated successfully.' }
        format.json { render json: { status: 'success', message: 'Client status updated successfully' } }
      end
    else
      respond_to do |format|
        format.js
        format.html { redirect_to request.referrer, alert: @sys_user.errors.full_messages.join(', ') }
        format.json { render json: { status: 'error', message: @sys_user.errors.full_messages.join(', ') }, status: :unprocessable_entity }
      end
    end
  end

  def view_history
    @start_date = Date.today.beginning_of_month
    @end_date = Date.today.end_of_month
    if params[:q].present?
      @start_date = params[:q][:created_at_gteq] if params[:q][:created_at_gteq].present?
      @end_date = params[:q][:created_at_lteq] if params[:q][:created_at_lteq].present?
      @item_id = params[:q][:item_id_eq] if params[:q][:item_id_eq].present?
      if params[:q][:created_at_lteq].present?
        params[:q][:created_at_lteq] =
          params[:q][:created_at_lteq].to_date.end_of_day
      end
    end
    @event = %w[create update destroy]
    @q = PaperTrail::Version.where(item_type: 'SysUser').order('created_at desc').ransack(params[:q])
    @cms_user_logs = @q.result.page(params[:page])
    respond_to do |format|
      format.js
    end
  end

  def convert_to_sys_user
    SysUser.find(params[:crm_id]).update(for_crms: false)
    respond_to do |format|
      format.html { redirect_to request.referrer, notice: 'CRM Data was successfully converted to User Data.' }
    end
  end

  def update_credit_status
    request.format = :js unless request.format == :json
    @sys_user = SysUser.find(params[:id])
    credit_status = params[:sys_user]&.dig(:credit_status) || params[:credit_status]
    if @sys_user.update(credit_status: credit_status)
      respond_to do |format|
        format.js
        format.html { redirect_to crms_path, notice: 'Credit status updated successfully.' }
        format.json { render json: { status: 'success', message: 'Credit status updated successfully' } }
      end
    else
      respond_to do |format|
        format.js
        format.html { redirect_to crms_path, alert: @sys_user.errors.full_messages.join(', ') }
        format.json { render json: { status: 'error', message: @sys_user.errors.full_messages.join(', ') }, status: :unprocessable_entity }
      end
    end
  end

  def dashboard
    @leads_scope = get_leads_scope_for_role
    dashboard_analytics
    daily_activity_metrics
    lead_status_breakdown
    source_breakdown
    crm_charts_crms
    @staff_performance = staff_performance_data if current_user.super_admin? || current_user.admin? || current_user.staff?
    render_dashboard_by_role
  end

  def filter_leads
    @leads_scope = get_leads_scope_for_role
    # apply_filters
    @q = @leads_scope.order('id desc').ransack(params[:q])
    @custom_pagination = params[:limit].present? ? params[:limit] : 25
    @custom_pagination = @pos_setting.custom_pagination['sys_users'] if @pos_setting&.custom_pagination.present? && @pos_setting&.custom_pagination['sys_users'].present?
    @sys_users = @q.result.page(params[:page]).per(@custom_pagination)
    index_search_data
    respond_to do |format|
      format.html { render 'filtered_leads' }
      format.js { render 'filtered_leads' }
    end
  end

  def bulk_assign_agent
    unless current_user.admin? || current_user.super_admin? || current_user.staff?
      render json: { status: 'error', message: 'You do not have permission to assign agents.' }, status: :forbidden
      return
    end

    if params[:ids].blank? || params[:ids].empty?
      render json: { status: 'error', message: 'Please select at least one lead.' }, status: :unprocessable_entity
      return
    end

    if params[:agent_id].blank?
      render json: { status: 'error', message: 'Please select an agent.' }, status: :unprocessable_entity
      return
    end

    agent = User.find_by(id: params[:agent_id])
    unless agent
      render json: { status: 'error', message: 'Invalid agent selected.' }, status: :unprocessable_entity
      return
    end

    begin
      leads = SysUser.where(id: params[:ids], for_crms: [true, false])
      updated_count = leads.update_all(credit_status: params[:agent_id])
      
      render json: { 
        status: 'ok', 
        message: "#{updated_count} lead(s) successfully assigned to #{agent.name}.",
        agent_name: agent.name,
        updated_count: updated_count
      }
    rescue StandardError => e
      Rails.logger.error("Bulk assign agent failed: #{e.class} - #{e.message}")
      render json: { status: 'error', message: "An error occurred while assigning agents: #{e.message}" }, status: :internal_server_error
    end
  end

  def unassigned_leads
    # base scope based on role (same pattern as dashboard/filter_leads)
    @leads_scope = get_leads_scope_for_role
  
    # force “unassigned” filter into params so we can reuse apply_filters
    params[:unassigned] = 'true' if params[:unassigned].blank?
  
    # run generic filters (includes unassigned filter)
    apply_filters
  
    # pagination settings (same style as index/filter_leads)
    @custom_pagination = params[:limit].present? ? params[:limit] : 25
    if @pos_setting&.custom_pagination.present? &&
       @pos_setting.custom_pagination['sys_users'].present?
      @custom_pagination = @pos_setting.custom_pagination['sys_users']
    end
  
    @sys_users = @q.result.page(params[:page]).per(@custom_pagination)
    index_search_data
    crm_charts_crms
  
    # render a role‑specific view (see next section)
    if current_user.super_admin?
      render 'index_superadmin'
    elsif current_user.admin?
      render 'index_admin'
    elsif current_user.staff? || current_user.salesman?
      render 'index_staff'
    else
      redirect_to crms_path, alert: 'Access denied'
    end
  end

  private

  def source_breakdown
    @source_labels = @pos_setting.extra_settings['source'] if @pos_setting.extra_settings['source'].present?
  
    @source_counts = {}
  
    @source_labels.each do |label|
      if label == "Others"
        @source_counts[label] =
          @leads_scope.where("cms_data->'$.source' IS NULL OR cms_data->'$.source' = '' OR cms_data->'$.source' = ?", label.downcase).count
      else
        @source_counts[label] =
          @leads_scope.where("cms_data->'$.source' = ?", label.downcase).count
      end
    end
  end

  def check_dashboard_access
    unless current_user.super_admin? || current_user.admin? || current_user.staff? || current_user.salesman?
      redirect_to crms_path, alert: 'Access denied'
    end
  end

  def get_leads_scope_for_role
    if current_user.super_admin? || current_user.admin?
      SysUser.where(for_crms: [true, false])
    elsif current_user.staff?
      SysUser.where(for_crms: [true, false], credit_status: current_user.id)
    else
      SysUser.none
    end
  end

  def dashboard_analytics
    @total_leads = @leads_scope.count
    @dead_leads = @leads_scope.where("cms_data->'$.deal_status' = ?", 'dead').count
    @closed_leads = @leads_scope.where("cms_data->'$.deal_status' = ?", 'closed').count
  end

  def daily_activity_metrics
    today = Date.today
    @todays_leads = @leads_scope.where(created_at: today.beginning_of_day..today.end_of_day).count
    @todays_assigned_leads = @leads_scope.where(created_at: today.beginning_of_day..today.end_of_day)
                                          .where.not(credit_status: [nil, 0]).count
    @todays_unassigned_leads = @todays_leads - @todays_assigned_leads
  end

  def lead_status_breakdown
    @lead_status_counts = @leads_scope.group("cms_data->'$.client_status'").count.except(nil, '', '""')
    @lead_status_names = @lead_status_counts.keys.compact.map { |a| a.gsub(' ', '-') }
  end

  def staff_performance_data
    staff_ids = if current_user.super_admin?
                  User.where(created_by_id: current_user.id).pluck(:id)
                elsif current_user.admin?
                  User.where(created_by_id: current_user.id, roles_mask: User.mask_for(:staff)).pluck(:id)
                else
                  []
                end

    staff_ids.map do |staff_id|
      staff = User.find_by(id: staff_id)
      next unless staff

      assigned_leads = SysUser.where(for_crms: [true, false], credit_status: staff_id)
      total_assigned = assigned_leads.count
      active_leads = assigned_leads.where("cms_data->'$.deal_status' != ? AND cms_data->'$.deal_status' != ?", 'closed', 'dead').count
      deal_leads = assigned_leads.where("cms_data->'$.deal_status' = ?", 'in process').count
      closed_deals = assigned_leads.where("cms_data->'$.deal_status' = ?", 'closed').count
      performance = total_assigned > 0 ? ((closed_deals.to_f / total_assigned) * 100).round(2) : 0

      {
        staff: staff,
        total_assigned: total_assigned,
        active_leads: active_leads,
        deal_leads: deal_leads,
        closed_deals: closed_deals,
        performance: performance
      }
    end.compact
  end

  def apply_filters
    filtered_scope = @leads_scope
    
    # Apply deal_status filter
    if params[:deal_status].present?
      filtered_scope = filtered_scope.where("cms_data->'$.deal_status' = ?", params[:deal_status].downcase)
    end
    
    # Apply client_status filter
    if params[:client_status].present?
      filtered_scope = filtered_scope.where("cms_data->'$.client_status' = ?", params[:client_status].downcase)
    end
    
    # Apply assigned_to filter
    if params[:assigned_to].present?
      filtered_scope = filtered_scope.where(credit_status: params[:assigned_to])
    end
    
    # Apply date filter
    if params[:date_filter] == 'today'
      today = Date.today
      filtered_scope = filtered_scope.where(created_at: today.beginning_of_day..today.end_of_day)
    end
    
    # Apply unassigned filter
    if params[:unassigned] == 'true'
      filtered_scope = filtered_scope.where(credit_status: [nil, 0])
    end
    
    # Apply assigned filter (for today assigned leads)
    if params[:assigned] == 'true' && params[:date_filter] == 'today'
      filtered_scope = filtered_scope.where.not(credit_status: [nil, 0])
    end
    
     # NEW: source filter
    if params[:source].present?
      if params[:source] == 'Others'
        filtered_scope = filtered_scope.where("cms_data->'$.source' IS NULL OR cms_data->'$.source' = ''")
      else
        filtered_scope = filtered_scope.where("LOWER(cms_data->'$.source') = ?", params[:source].downcase)
      end
    end

    # Apply active filter
    if params[:active] == 'true'
      filtered_scope = filtered_scope.where("cms_data->'$.deal_status' != ? AND cms_data->'$.deal_status' != ?", 'closed', 'dead')
    end
    
    # Now apply ransack on the filtered scope
    @q = filtered_scope.order('id desc').ransack(params[:q])
  end

  def render_dashboard_by_role
    if current_user.super_admin?
      render 'dashboard_superadmin'
    elsif current_user.admin?
      render 'dashboard_admin'
    elsif current_user.staff?
      render 'dashboard_staff'
    elsif current_user.salesman?
      render 'dashboard_salesman'
    else
      redirect_to crms_path, alert: 'Access denied'
    end
  end

  def sys_user_params
    params.require(:sys_user).permit(
      :code,
      :cnic,
      :name,
      :user_type_id,
      :user_group,
      :status,
      :occupation,
      :credit_status,
      :credit_limit,
      :opening_balance,
      :profile_image,
      :balance,
      :gst,
      :ntn,
      :father,
      :nom_name,
      :nom_father,
      :nom_cnic,
      :nom_relation,
      :for_crms,
      contact_attributes: %i[
        id
        address
        home
        office
        mobile
        fax
        email
        comment
        status
        city_id
        country_id
        sys_user_id
        permanent_address
      ],
      notes_attributes: %i[
        id
        message
        assigned_to_id
        created_by
        notable_id
        notable_type
        _destroy
      ],
      follow_ups_attributes: %i[
        id
        reminder_type
        task_type
        priority
        assigned_to_id
        created_by
        date
        comment
        followable_id
        followable_type
        _destroy
      ],
      cms_data: {}
    )
  end

  def set_sys_user
    @sys_user = SysUser.find(params[:id])
  end

  def download_associated_pdf
    @sys_users = @q.result
    generate_pdf(@sys_users, 'CRM', 'pdf.html', 'A4', false, 'crms/crm_associated_data.pdf.erb')
  end

  def new_edit_data
    @user_types = UserType.all
    @cities = City.all
    @countries = Country.all
    @user_groups = UserGroup.all
    @staff = Staff.where(staff_type: 'active')
    @pos_setting = PosSetting.last
    @project_name = get_setting('project_name')
    @client_type = get_setting('client_type')
    @client_status = get_setting('client_status')
    @category = get_setting('category')
    @deal_stat = get_setting('deal_status')
    @source = get_setting('source')
    created_by_ids = current_user.created_by_ids_list_to_view
    # roles_mask = current_user.allowed_to_view_roles_mask_for
    @users = User.where('company_type=? or created_by_id=?', current_user.company_type, created_by_ids) if current_user.super_admin? || current_user.admin? || current_user.staff? || current_user.salesman?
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

  def send_email_file
    EmailJob.perform_later(@q.result.as_json, 'crms/index.pdf.erb', params[:email_value],
                           params[:email_choice], params[:subject], params[:body],
                           current_user, 'crms')
    flash[:notice] = if params[:email_value].present?
                       "Email has been sent to #{params[:email_value]}"
                     else
                       "Email has been sent to #{current_user.email}"
                     end
    redirect_to crms_path
  end

  def export_file
    @sys_user = SysUser.all
    header_for_csv = %w[id number name agent_id plot_size short_details project_name client_type client_status
                        category deal_status source]
    data_for_csv = get_data_for_crm_export
    generate_csv(data_for_csv, header_for_csv, 'CRM')
  end

  def index_search_data
    @options_for_select = SysUser.all
    created_by_ids = current_user.created_by_ids_list_to_view
    @all_agents = User.where('company_type=? or created_by_id=?', current_user.company_type, created_by_ids).pluck(:name,
                                                                                                                   :id)
    @all_user = SysUser.where(for_crms: [true, nil])
    @all_plot_sizes = SysUser.pluck(:ntn).uniq
    @user_types = UserType.all
    @user_groups = UserGroup.all
    @total_followups = FollowUp.where(followable_type: 'SysUser').group(:followable_id).count
    @follow_up_count = FollowUp.where(created_at: Time.current.all_day).count
  end

  def get_setting(setting_name)
    @pos_setting&.extra_settings&.dig(setting_name)&.map(&:downcase) || []
  end
end

def crm_charts_crms
  @total_agent_count = SysUser.group(:credit_status).count.except(0, nil).sort.to_h
  agent_ids = @total_agent_count.keys
  @agent_name = User.where(id: agent_ids).pluck(:name).map { |a| a.gsub(' ', '-') }
  @agent_count = @total_agent_count.values

  puts "----------------CRMS CHARTS---------------------------------"
  puts "current_user: #{current_user.inspect}"
  puts "current_user.super_admin?: #{current_user.super_admin?}"
  puts "current_user.admin?: #{current_user.admin?}"
  puts "current_user.staff?: #{current_user.staff?}"
  puts "current_user.salesman?: #{current_user.salesman?}"
  puts "-------------------------------------------------"

  @deal_status_count = SysUser.where(for_crms: [true, false], credit_status: current_user&.id).group("cms_data->'$.deal_status'").count.except(nil, '', '""')
  @client_count = SysUser.where(for_crms: [true, false], credit_status: current_user&.id).group("cms_data->'$.client_type'").count.except(nil, '', '""')
  @category_count = SysUser.where(for_crms: [true, false], credit_status: current_user&.id).group("cms_data->'$.category'").count.except(nil, '', '""')
  @project_count = SysUser.where(for_crms: [true, false], credit_status: current_user&.id).group("cms_data->'$.project_name'").count.except(nil, '', '""')
  @client_status_count = SysUser.where(for_crms: [true, false], credit_status: current_user&.id).group("cms_data->'$.client_status'").count.except(nil, '', '""')
  @client_source_count = SysUser.where(for_crms: [true, false], credit_status: current_user&.id).group("cms_data->'$.source'").count.except(nil, '', '""')

  if current_user.super_admin?
    @deal_status_count = SysUser.group("cms_data->'$.deal_status'").count.except(nil, '', '""')
    @client_count = SysUser.group("cms_data->'$.client_type'").count.except(nil, '', '""')
    @category_count = SysUser.group("cms_data->'$.category'").count.except(nil, '', '""')
    @project_count = SysUser.group("cms_data->'$.project_name'").count.except(nil, '', '""')
    @client_status_count = SysUser.group("cms_data->'$.client_status'").count.except(nil, '', '""')
    @client_source_count = SysUser.group("cms_data->'$.source'").count.except(nil, '', '""')
  end

  @deal_status = @deal_status_count.keys.compact.map { |a| a.gsub(' ', '-') }
  @deal_count = @deal_status_count.values

  @ct_name = @client_count.keys.compact.map { |a| a.gsub(' ', '-') }
  @ct_type = @client_count.values

  @ctg_name = @category_count.keys.compact.map { |a| a.gsub(' ', '-') }
  @ctg_count = @category_count.values

  @prg_name = @project_count.keys.compact.map { |a| a.gsub(' ', '-') }
  @prg_count = @project_count.values

  @client_status_name = @client_status_count.keys.compact.map { |a| a.gsub(' ', '-') }
  @client_count = @client_status_count.values

  @client_source_name = @client_source_count.keys.compact.map { |a| a.gsub(' ', '-') }
  @client_source_type = @client_source_count.values

end

