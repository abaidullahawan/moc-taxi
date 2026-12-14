# frozen_string_literal: true

# Team Members Pool controller (v2 CRM).
# A Pool groups team members (Users) under a single Project. A team member
# can belong to many pools (many-to-many via pool_members).
class V2::Zerobase::PoolsController < ApplicationController
  include PdfCsvGeneralMethod

  before_action :check_access
  before_action :require_pool_manager
  before_action :set_per_page_pagination, only: %i[index]
  before_action :set_basic_data
  before_action :set_model_object, only: %i[show edit update destroy add_members remove_member toggle_status]
  before_action :set_form_data, only: %i[new edit create update show add_members]

  require 'tempfile'
  require 'csv'

  # GET /v2/:ns/pools
  def index
    @options_for_select = @model_name.constantize.all
    @options_for_archive_select = @model_name.constantize.only_deleted

    @q = @model_name.constantize.includes(:lead_project, :pool_members).ransack(params[:q])
    @deleted = @model_name.constantize.only_deleted.includes(:lead_project).ransack(params[:d], search_key: :d)
    @q.sorts = 'id asc' if @q.sorts.empty? && @q.result.any?
    @deleted.sorts = 'id asc' if @deleted.sorts.empty? && @deleted.result.any?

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
    @all_files = (pdf_paths + csv_paths).sort_by { |path| File.mtime(path) }.reverse.map { |path| File.basename(path) }
  end



  # GET /v2/:ns/pools/1
  def show
    @versions = PaperTrail::Version
                .where(item_type: @model_name, item_id: @model_object.id)
                .order(created_at: :desc)
                .limit(20)

    user_ids = @versions.pluck(:whodunnit).uniq.compact
    @user_list = User.where(id: user_ids).pluck(:id, :name).to_h
  end

  # GET /v2/:ns/pools/new
  def new
    @model_object = @model_name.constantize.new
    @model_object.code = next_pool_code
  end

  # GET /v2/:ns/pools/1/edit
  def edit
  end

  # POST /v2/:ns/pools
  def create
    @model_object = @model_name.constantize.new(model_object_params.except(:member_ids))
    @model_object.manager_id = current_user.id
    begin
      @model_object.save!
      sync_members!
      respond_to do |format|
        format.html { redirect_to send("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.underscore.humanize} was successfully created." }
        format.json { render :show, status: :created, location: @model_object }
      end
    rescue ActiveRecord::RecordInvalid
      respond_to do |format|
        format.js   { render :create_error }
        format.html { redirect_to send("new_v2_#{@pos_setting_sys_type_downcase}_#{@object_name}_path"), alert: @model_object.errors.full_messages.join(", ") }
      end
    end
  end

  # PATCH/PUT /v2/:ns/pools/1
  def update
    begin
      @model_object.update!(model_object_params.except(:member_ids))
      sync_members!
      respond_to do |format|
        format.html { redirect_to send("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.underscore.humanize} was successfully updated." }
        format.json { render :show, status: :ok, location: @model_object }
      end
    rescue ActiveRecord::RecordInvalid
      respond_to do |format|
        format.js   { render :update_error }
        format.html { redirect_to send("edit_v2_#{@pos_setting_sys_type_downcase}_#{@object_name}_path", @model_object), alert: @model_object.errors.full_messages.join(", ") }
      end
    end
  end

  # DELETE /v2/:ns/pools/1
  def destroy
    @model_object.destroy! unless @model_object.deleted?
    respond_to do |format|
      flash.now[:notice] = "#{@model_name.underscore.humanize} was successfully Deleted."
      format.js
      format.html { redirect_to send("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.underscore.humanize} was successfully Deleted." }
      format.json { render :show, status: :ok, location: @model_object }
    end
  end

  def restore
    @model_object = @model_name.constantize.only_deleted.find(params[:id])
    @model_object.restore!
    respond_to do |format|
      flash.now[:notice] = "#{@model_name.underscore.humanize} was successfully Restored."
      format.js
      format.html { redirect_to send("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.underscore.humanize} was successfully Restored." }
    end
  end

  def really_destroy
    @model_object = @model_name.constantize.only_deleted.find(params[:id])
    @model_object.really_destroy!
    respond_to do |format|
      flash.now[:notice] = "#{@model_name.underscore.humanize} was deleted permanently."
      format.js
      format.html { redirect_to send("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.underscore.humanize} was deleted permanently." }
    end
  end

  # POST /v2/:ns/pools/1/add_members  (params[:user_ids] - array of User ids)
  def add_members
    user_ids = Array(params[:user_ids]).reject(&:blank?).map(&:to_i)
    user_ids &= member_candidate_ids
    new_ids = user_ids - @model_object.member_ids

    if new_ids.empty?
      redirect_to pool_show_url, alert: 'No new team members were selected.'
    else
      new_ids.each { |uid| @model_object.pool_members.find_or_create_by(user_id: uid) }
      redirect_to pool_show_url, notice: "#{new_ids.size} member(s) added to the pool."
    end
  end

  # PATCH /v2/:ns/pools/1/toggle_status
  def toggle_status
    @model_object.update(status: @model_object.active? ? :inactive : :active)
    redirect_back fallback_location: send("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"),
                  notice: "Pool marked #{@model_object.status}."
  end

  # DELETE /v2/:ns/pools/1/remove_member?user_id=
  def remove_member
    @model_object.pool_members.where(user_id: params[:user_id]).destroy_all
    redirect_to pool_show_url, notice: 'Member removed from the pool.'
  end

  private

  def set_model_object
    # with_deleted: a repeated DELETE for a row already gone must not 404, or
        # crm_scaffold.js falls back to a real POST and flashes on the next page.
        @model_object = @model_name.constantize.with_deleted.find(params[:id])
  end

  # Suggested code for a new pool (e.g. POOL-0001), based on the next id.
  # Uses with_deleted so soft-deleted pools don't cause a duplicate code.
  def next_pool_code
    "POOL-%04d" % ((Pool.with_deleted.maximum(:id) || 0) + 1)
  end

  # Pool management is restricted to super admins and developers — the same
  # pair that manages user accounts. Keep in step with the sidebar and quick
  # menu gates (current_user.super_admin? || current_user.developer?), or the
  # entry shows and the page bounces.
  def require_pool_manager
    return if current_user&.super_admin? || current_user&.developer?

    respond_to do |format|
      format.html { redirect_to root_path, alert: 'You are not authorized to manage lead pools.' }
      format.json { render json: { error: 'forbidden' }, status: :forbidden }
      format.js   { head :forbidden }
    end
  end

  def set_basic_data
    @table_name  = 'pools'
    @object_name = 'pool'
    @model_name  = 'Pool'
  end

  def set_form_data
    @projects = LeadProject.order(:title)
    @available_members = member_candidates.order(:name)
  end

  # Any user of the current company can be put in a pool -- only super admins
  # and developers reach this controller (require_pool_manager). This used to
  # require a manager_id or the team_member role, which silently hid agents
  # created on the Users page without a manager (AAZ Estate: 7 of 25 users).
  #
  # users is one table shared by every company, so scope to the tenant this
  # request is connected to (set_company_type), never User.all. Developer
  # accounts are platform staff, not company members, and their company_type
  # follows whatever tenant they last switched to.
  def member_candidates
    company = RequestStore.store[:company_type].presence || super_admin_company_name
    User.where(company_type: company).where("roles_mask & ? = 0", User.mask_for(:developer))
  end

  def member_candidate_ids
    @member_candidate_ids ||= member_candidates.pluck(:id)
  end

  def model_object_params
    params.require(@object_name).permit(:name, :code, :comment, :lead_project_id, :rule, :status, member_ids: [])
  end

  # Assign pool members after the pool is persisted. has_many :through does not
  # reliably save join rows via mass-assignment on a new record, so we set the
  # ids explicitly on the saved record. Only runs when the form submitted the
  # field, and is restricted to the manager's visible team members.
  def sync_members!
    raw = params.fetch(@object_name, {})
    return unless raw.key?(:member_ids)

    desired = Array(raw[:member_ids]).reject(&:blank?).map(&:to_i)
    desired &= member_candidate_ids
    current = @model_object.member_ids

    to_remove = current - desired
    to_add    = desired - current

    @model_object.pool_members.where(user_id: to_remove).destroy_all if to_remove.any?
    to_add.each { |uid| @model_object.pool_members.find_or_create_by(user_id: uid) }
  end

  def export_file
    export_data(@model_name.to_s)
  end

  def pool_show_url
    send("v2_#{@pos_setting_sys_type_downcase}_#{@object_name}_url", @model_object)
  end
end
