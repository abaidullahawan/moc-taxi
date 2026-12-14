# frozen_string_literal: true

# FollowUps Controller
class V2::Zerobase::FollowUpsController < ApplicationController
  include PdfCsvGeneralMethod
  include V2::Pos::CitiesHelper

  # Ransack keys mirrored between +q+ (active) and +d+ (archived) so both listings stay aligned.
  FOLLOW_UP_SYNCED_RANSACK_KEYS = %w[
    followable_id_eq assigned_to_id_eq task_type_id_eq
    task_type_or_priority_or_comment_cont
    s
  ].freeze

  helper_method :follow_up_filtered_tab_url

  before_action :check_access
  before_action :set_per_page_pagination, only: %i[index]
  before_action :set_basic_data
  before_action :set_model_object, only: %i[show edit update destroy]
  before_action :set_follow_up_users, only: %i[index]

  require 'tempfile'
  require 'csv'

  # GET /follow_ups
  # GET /follow_ups.json
  def set_follow_up_users
    vid = current_user.visible_team_member_ids
    roles_mask = current_user.allowed_to_view_roles_mask_for
    @follow_up_gadets = follow_ups_visible_scope.group(:reminder_type).count
    @users = User.where(id: vid, roles_mask: roles_mask)
                 .where(company_type: current_user.superAdmin.company_type)
                 .order(:name)
  end

  def index
    # CRM contacts assigned into this user's hierarchy (same idea as CRM / team visibility).
    vid = current_user.visible_team_member_ids
    @options_for_select = SysUser.where(for_crms: [true, false], credit_status: vid).order(:name)

    base_scope = follow_ups_visible_scope.includes(:assigned_user, :task_type, :followable)
    q_for_search = follow_up_ransack_q_params
    base_for_tab_counts = base_scope.ransack(q_for_search).result
    active_for_tab_counts = exclude_complete_lead_follow_ups(base_for_tab_counts)
    @model_listing_all_total = active_for_tab_counts.count
    @follow_up_tab_counts = {
      overdue: active_for_tab_counts.where('follow_ups.date < ?', Time.current.beginning_of_day).count,
      today: active_for_tab_counts.where(date: Time.zone.today.all_day).count,
      future: active_for_tab_counts.where('follow_ups.date > ?', Time.zone.today.end_of_day).count,
      complete: base_for_tab_counts.where(followable_type: 'Lead', is_complete: true).count
    }

    scoped = apply_follow_up_date_tab_scope(base_scope, params[:tab])
    @q = scoped.ransack(q_for_search)
    @deleted = follow_ups_visible_scope
                   .only_deleted
                   .includes(:assigned_user, :task_type, :followable)
                   .ransack(follow_up_ransack_d_params)

    @q.sorts = 'date desc' if @q.sorts.empty? && @q.result.any?
    @deleted.sorts = 'date desc' if @deleted.sorts.empty? && @deleted.result.any?
    @model_listing = @q.result.page(params[:page]).per(@custom_pagination)
    @deleted_data = @deleted.result.page(params[:page]).per(@custom_pagination)

    @csv_templates = CsvTemplate.where(table_name: @table_name)
    @pdf_templates = PdfTemplate.where(table_name: @table_name)
    @reports = Report.where(report_model: @table_name)

    @deleted_total = @deleted.result.count
    @model_listing_total = @q.result.count

    download_csv_file(table_name: @table_name, method_name: 'index', controller_name: "#{@table_name}_controller") if request[:csv].present?
    download_pdf_file(table_name: @table_name, method_name: 'index', controller_name: "#{@table_name}_controller") if params[:pdf].present?
    send_email_file if params[:email].present?
    export_file if params[:export_data].present?

    @company_type = super_admin_company_name
    pdf_paths = export_file_paths(:pdf, "#{@table_name}_controller")
    csv_paths = export_file_paths(:csv, "#{@table_name}_controller")

    @all_files = (pdf_paths + csv_paths)
                 .sort_by { |path| File.mtime(path) }
                 .reverse
                 .map { |path| File.basename(path) }
  end



  # GET /follow_ups/1
  # GET /follow_ups/1.json
  def show
    @versions = PaperTrail::Version
                .where(item_type: @model_name, item_id: @model_object.id)
                .order(created_at: :desc)
                .limit(20)

    user_ids = @versions.pluck(:whodunnit).uniq.compact
    users = User.where(id: user_ids).pluck(:id, :name)
    @user_list = users.to_h
  end

  # GET /follow_ups/new
  def new
    @model_object = @model_name.constantize.new
  end

  # GET /follow_ups/1/edit
  def edit; end

  # POST /follow_ups
  # POST /follow_ups.json
  def create
    @model_object = @model_name.constantize.new(model_object_params)
    begin
      @model_object.save!
      respond_to do |format|
        format.html { redirect_to send("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.underscore.humanize} was successfully created." }
        format.json { render :show, status: :created, location: @model_object }
      end
    rescue ActiveRecord::RecordInvalid
      respond_to do |format|
        format.js { render :create_error }
        format.html { redirect_to send("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_path"), alert: @model_object.errors.full_messages.join(', ') }
      end
    end
  end

  # PATCH/PUT /follow_ups/1
  # PATCH/PUT /follow_ups/1.json
  def update
    begin
      @model_object.update!(model_object_params)
      respond_to do |format|
        format.html { redirect_to send("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.underscore.humanize} was successfully updated." }
        format.json { render :show, status: :ok, location: @model_object }
      end
    rescue ActiveRecord::RecordInvalid
      respond_to do |format|
        format.js { render :update_error }
        format.html { redirect_to send("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_path"), alert: @model_object.errors.full_messages.join(', ') }
      end
    end
  end

  # DELETE /follow_ups/1
  # DELETE /follow_ups/1.json
  def destroy
    begin
      @model_object.destroy! unless @model_object.deleted?
      respond_to do |format|
        flash.now[:notice] = "#{@model_name.underscore.humanize} was successfully Deleted."
        format.js
        format.html { redirect_to send("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.underscore.humanize} was successfully Deleted." }
        format.json { render :show, status: :ok, location: @model_object }
      end
    rescue ActiveRecord::RecordInvalid
      respond_to do |format|
        flash.now[:alert] = @model_object.errors.full_messages.join(', ')
        format.js { render :update_error }
        format.html { redirect_to send("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_path"), alert: @model_object.errors.full_messages.join(', ') }
      end
    end
  end

  def restore
    @model_object = follow_ups_visible_scope.only_deleted.find(params[:id])
    @model_object.restore!

    respond_to do |format|
      flash.now[:notice] = "#{@model_name.underscore.humanize} was successfully Restored."
      format.js
      format.html { redirect_to send("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.underscore.humanize} was successfully Restored." }
      format.json { render :show, status: :ok, location: @model_object }
    end
  end

  def really_destroy
    @model_object = follow_ups_visible_scope.only_deleted.find(params[:id])
    @model_object.really_destroy!

    respond_to do |format|
      flash.now[:notice] = "#{@model_name.underscore.humanize} was deleted permanently."
      format.js
      format.html { redirect_to send("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.underscore.humanize} was deleted permanently." }
      format.json { render :show, status: :ok, location: @model_object }
    end
  end

  # Preserves search params when linking to Overdue / Today / Future tabs (and shared partials).
  def follow_up_filtered_tab_url(tab_key)
    query = params.permit(:limit, :follow_up_date_from, :follow_up_date_to, :tab, q: {}, d: {}).to_h.symbolize_keys
    query[:page] = 1
    if tab_key.to_s == 'search'
      query.delete(:tab)
    else
      query[:tab] = tab_key.to_s
    end
    send("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_path", query)
  end

  private

  def set_model_object
    @model_object = follow_ups_visible_scope
                     .includes(:user, :followable, :assigned_user, :task_type)
                     .find(params[:id])
  end

  # Super admin / admin: own follow-ups plus all descendants in the created_by tree.
  # Managers: self plus recursive team_members. Others: own assignments only.
  # Mirrors V2 team members / listing patterns (see User#visible_team_member_ids).
  def follow_ups_visible_scope
    FollowUp.where(assigned_to_id: current_user.visible_team_member_ids)
  end

  def set_basic_data
    @table_name = 'follow_ups'
    @object_name = 'follow_up'
    @model_name = 'FollowUp'
  end

  def follow_up_ransack_q_params
    q_hash = follow_up_raw_ransack_params(:q).stringify_keys
    d_hash = follow_up_raw_ransack_params(:d).stringify_keys
    follow_up_fill_synced_filters!(q_hash, d_hash)
    merge_follow_up_shared_date_into_ransack(q_hash, tab: params[:tab], sync_display: true)
  end

  def follow_up_ransack_d_params
    d_hash = follow_up_raw_ransack_params(:d).stringify_keys
    q_hash = follow_up_raw_ransack_params(:q).stringify_keys
    follow_up_fill_synced_filters!(d_hash, q_hash)
    merge_follow_up_shared_date_into_ransack(d_hash, tab: 'archived', sync_display: false)
  end

  def follow_up_fill_synced_filters!(target, source)
    FOLLOW_UP_SYNCED_RANSACK_KEYS.each do |key|
      src = source[key]
      next if src.blank? && src != false
      next if target[key].present?

      target[key] = src
    end
  end

  def follow_up_raw_ransack_params(key)
    raw = params[key]
    return {} if raw.blank?

    raw.permit!.to_unsafe_h
  end

  # Shared +follow_up_date_from+ / +follow_up_date_to+ apply to both active and archived searches.
  # Pass +tab: 'archived'+ for deleted search so Past/Today/Future limits are not applied there.
  def merge_follow_up_shared_date_into_ransack(h, tab:, sync_display: false)
    h = (h || {}).deep_dup
    h = h.stringify_keys

    if params[:follow_up_date_from].present?
      t = parse_follow_up_date_param(params[:follow_up_date_from], :beginning_of_day)
      h['date_gteq'] = t if t
    end
    if params[:follow_up_date_to].present?
      t = parse_follow_up_date_param(params[:follow_up_date_to], :end_of_day)
      h['date_lteq'] = t if t
    end

    clamp_follow_up_ransack_dates_for_tab!(h, tab)
    sync_follow_up_shared_date_fields_to_clamped_ransack!(h) if sync_display
    h
  end

  # Keeps date range filters inside Past / Today / Future tab semantics (also updates displayed inputs).
  def clamp_follow_up_ransack_dates_for_tab!(h, tab)
    h = h.stringify_keys
    case tab.to_s
    when 'overdue'
      latest = Time.zone.yesterday.end_of_day
      if h['date_gteq'].present?
        g = h['date_gteq'].in_time_zone
        h.delete('date_gteq') if g > latest
      end
      if h['date_lteq'].present?
        l = h['date_lteq'].in_time_zone
        h['date_lteq'] = [l, latest].min
      end
    when 'today'
      start = Time.zone.today.beginning_of_day
      fin = Time.zone.today.end_of_day
      if h['date_gteq'].present?
        g = h['date_gteq'].in_time_zone
        h['date_gteq'] = [[g, start].max, fin].min
      end
      if h['date_lteq'].present?
        l = h['date_lteq'].in_time_zone
        h['date_lteq'] = [[l, start].max, fin].min
      end
    when 'future'
      cutoff = Time.zone.today.end_of_day
      earliest = Time.zone.tomorrow.beginning_of_day
      if h['date_gteq'].present?
        g = h['date_gteq'].in_time_zone
        h['date_gteq'] = g <= cutoff ? earliest : g
      end
      if h['date_lteq'].present?
        l = h['date_lteq'].in_time_zone
        h.delete('date_lteq') if l <= cutoff
      end
    end

    if h['date_gteq'].present? && h['date_lteq'].present? && h['date_gteq'] > h['date_lteq']
      h.delete('date_lteq')
    end
    h
  end

  def sync_follow_up_shared_date_fields_to_clamped_ransack!(h)
    h = h.stringify_keys
    @follow_up_date_from_field = h['date_gteq']&.in_time_zone&.strftime('%Y-%m-%d')
    @follow_up_date_to_field   = h['date_lteq']&.in_time_zone&.strftime('%Y-%m-%d')
  end

  def parse_follow_up_date_param(value, edge)
    time = Time.zone.parse(value.to_s)
    edge == :beginning_of_day ? time.beginning_of_day : time.end_of_day
  rescue ArgumentError, TypeError
    nil
  end

  # Overdue / Today / Future / All exclude completed lead follow-ups; Complete tab shows only those.
  def apply_follow_up_date_tab_scope(scope, tab)
    case tab.to_s
    when 'overdue'
      exclude_complete_lead_follow_ups(scope.where('follow_ups.date < ?', Time.current.beginning_of_day))
    when 'today'
      exclude_complete_lead_follow_ups(scope.where(date: Time.zone.today.all_day))
    when 'future'
      exclude_complete_lead_follow_ups(scope.where('follow_ups.date > ?', Time.zone.today.end_of_day))
    when 'complete'
      scope.where(followable_type: 'Lead', is_complete: true)
    else
      exclude_complete_lead_follow_ups(scope)
    end
  end

  def exclude_complete_lead_follow_ups(scope)
    scope.where.not(followable_type: 'Lead', is_complete: true)
  end

  def model_object_params
    params.require(@object_name).permit(
      :reminder_type,
      :task_type_id,
      :priority,
      :date,
      :created_by,
      :comment,
      :assigned_to_id,
      :followable_type,
      :followable_id
    )
  end

  def export_file
    export_data(@model_name.to_s, data: follow_ups_visible_scope)
  end
end


