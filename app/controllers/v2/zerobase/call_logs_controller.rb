# frozen_string_literal: true

class V2::Zerobase::CallLogsController < ApplicationController
  include PdfCsvGeneralMethod
  include V2::Pos::AccountsHelper
  include CrmTeamVisibility

  before_action :check_access
  before_action :set_per_page_pagination, only: %i[index]
  before_action :set_basic_data
  before_action :set_model_object, only: %i[show edit update destroy]

  require 'tempfile'
  require 'csv'

  def index
    @options_for_select         = visible_call_logs
    @options_for_archive_select = visible_call_logs(CallLog.only_deleted)
    @options_for_group_select   = @model_name.constantize.call_types

    if @account_ids.present?
      @q = visible_call_logs.where(id: @account_ids).order('id asc').ransack(params[:q])
    else
      @q = visible_call_logs.order('id asc').ransack(params[:q])
    end

    @deleted = visible_call_logs(CallLog.only_deleted).ransack(params[:d], search_key: :d)
    @q.sorts = 'id asc' if @q.sorts.empty? && @q.result.any?
    @deleted.sorts = 'id asc' if @deleted.sorts.empty? && @deleted.result.any?

    @model_listing = @q.result.includes(:user, :lead).page(params[:page]).per(@custom_pagination)
    @deleted_data  = @deleted.result.page(params[:page]).per(@custom_pagination)

    @csv_templates = CsvTemplate.where(table_name: @table_name)
    @pdf_templates = PdfTemplate.where(table_name: @table_name)
    @reports       = Report.where(report_model: @table_name)

    @deleted_total        = @deleted.result.count
    @model_listing_total  = @q.result.count

    download_csv_file(table_name: @table_name, method_name: 'index', controller_name: "#{@table_name}_controller") if request[:csv].present?
    download_pdf_file(table_name: @table_name, method_name: 'index', controller_name: "#{@table_name}_controller") if params[:pdf].present?
    export_file if params[:export_data].present?

    @company_type = super_admin_company_name
    pdf_paths = export_file_paths(:pdf, "#{@table_name}_controller")
    csv_paths = export_file_paths(:csv, "#{@table_name}_controller")

    @all_files = (pdf_paths + csv_paths)
      .sort_by { |path| File.mtime(path) }
      .reverse
      .map { |path| File.basename(path) }
  end


  def show
    @versions = PaperTrail::Version
      .where(item_type: @model_name, item_id: @model_object.id)
      .order(created_at: :desc)
      .limit(20)

    user_ids = @versions.pluck(:whodunnit).uniq.compact
    users = User.where(id: user_ids).pluck(:id, :name)
    @user_list = users.to_h
  end

  def new
    @model_object = @model_name.constantize.new
    @options_for_group_select = @model_name.constantize.call_types
  end

  def edit
    @options_for_group_select = @model_name.constantize.call_types
  end

  def create
    @model_object = @model_name.constantize.new(model_object_params)
    @model_object.user_id ||= current_user&.id
    @model_object.channel ||= 'manual'
    begin
      @model_object.save!
      respond_to do |format|
        format.html { redirect_to send("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.underscore.humanize} was successfully created." }
        format.json { render :show, status: :created, location: @model_object }
      end
    rescue ActiveRecord::RecordInvalid => e
      respond_to do |format|
        format.js   { render :create_error }
        format.html { redirect_to send("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_path"), alert: @model_object.errors.full_messages.join(", ") }
      end
    end
  end

  def update
    begin
      @model_object.update!(model_object_params)
      respond_to do |format|
        format.html { redirect_to send("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.underscore.humanize} was successfully updated." }
        format.json { render :show, status: :ok, location: @model_object }
      end
    rescue ActiveRecord::RecordInvalid => e
      respond_to do |format|
        format.js   { render :update_error }
        format.html { redirect_to send("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_path"), alert: @model_object.errors.full_messages.join(", ") }
      end
    end
  end

  def destroy
    begin
      @model_object.destroy! unless @model_object.deleted?
      @model_listing = visible_call_logs
      respond_to do |format|
        flash.now[:notice] = "#{@model_name.underscore.humanize} was successfully Deleted."
        format.js
        format.html { redirect_to send("#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.underscore.humanize} was successfully Deleted." }
        format.json { render :show, status: :ok, location: @model_object }
      end
    rescue ActiveRecord::RecordInvalid => e
      respond_to do |format|
        flash.now[:alert] = @model_object.errors.full_messages.join(", ")
        format.js   { render :update_error }
        format.html { redirect_to send("#{@pos_setting_sys_type_downcase}_#{@table_name}_path"), alert: @model_object.errors.full_messages.join(", ") }
      end
    end
  end

  def restore
    @model_object = visible_call_logs(CallLog.only_deleted).find(params[:id])
    @model_object.restore!

    respond_to do |format|
      flash.now[:notice] = "#{@model_name.underscore.humanize} was successfully Restored."
      format.js
      format.html { redirect_to send("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.underscore.humanize} was successfully Restored." }
      format.json { render :show, status: :ok, location: @model_object }
    end
  end

  def really_destroy
    @model_object = visible_call_logs(CallLog.only_deleted).find(params[:id])
    @model_object.really_destroy!

    respond_to do |format|
      flash.now[:notice] = "#{@model_name.underscore.humanize} was deleted permanently."
      format.js
      format.html { redirect_to send("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.underscore.humanize} was deleted permanently." }
      format.json { render :show, status: :ok, location: @model_object }
    end
  end

  private

  def set_basic_data
    @table_name  = 'call_logs'
    @object_name = 'call_log'
    @model_name  = 'CallLog'
  end

  def set_model_object
    # with_deleted: acts_as_paranoid hides soft-deleted rows, so re-issuing a
    # DELETE for a row that is already gone raised RecordNotFound -> 404 ->
    # crm_scaffold.js fell back to a real form POST, whose html redirect stored a
    # session flash that then appeared on the next page load.
    @model_object = visible_call_logs(CallLog.with_deleted).find(params[:id])
  end

  # The calls this user may see: the admin tier (CrmTeamVisibility) sees the
  # whole company, everyone else the calls they or, for a team lead, their team
  # made (User#visible_team_member_ids, as the follow-ups listing does). Every
  # lookup goes through this, so another agent's call 404s by id too.
  #
  # base: CallLog, CallLog.only_deleted or CallLog.with_deleted.
  def visible_call_logs(base = CallLog)
    return base.all if team_admin_tier?

    base.where(user_id: current_user.visible_team_member_ids)
  end

  def model_object_params
    params.require(@object_name).permit(:caller_name, :phone_number, :own_number, :call_type, :duration, :notes, :called_at, :user_id, :sys_user_id, :lead_id)
  end

  def export_file
    export_data("#{@model_name}", data: visible_call_logs)
  end
end
