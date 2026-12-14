# frozen_string_literal: true

# Notes Controller -- the CRM "Notes" listing (lead notes).
#
# Notes were previously create-only, reachable solely from a lead's show page
# (top-level NotesController still serves #new/#create for that inline form).
# This controller is the listing/CRUD side, and lives under v2/zerobase so it
# picks up the CRM Tailwind shell via TAILWIND_CRM_BASE_CONTROLLERS.
#
# `controller_name` is "notes", which already exists in the module list in
# User#create_user_permission -- so check_access finds a permission row and does
# not blow up on nil the way a brand-new module name would.
class V2::Zerobase::NotesController < ApplicationController
  include PdfCsvGeneralMethod
  include V2::Pos::CitiesHelper
  include V2::Concerns::LeadsDashboardStats
  include CrmTeamVisibility

  before_action :check_access
  before_action :set_per_page_pagination, only: %i[index]
  before_action :set_basic_data
  before_action :set_model_object, only: %i[show edit update destroy]

  require 'tempfile'
  require 'csv'

  # GET /notes
  def index
    @options_for_select = visible_notes
    @options_for_archive_select = visible_notes(Note.only_deleted)

    @q = visible_notes.includes(:assigned_user, :user).with_attached_audio.ransack(params[:q])
    @deleted = visible_notes(Note.only_deleted).includes(:assigned_user, :user)
                   .ransack(params[:d], search_key: :d)

    # Newest note first: a notes listing is read chronologically, unlike the
    # settings tables this scaffold came from (which sort by id asc).
    @q.sorts = 'created_at desc' if @q.sorts.empty? && @q.result.any?
    @deleted.sorts = 'created_at desc' if @deleted.sorts.empty? && @deleted.result.any?

    @model_listing = @q.result.page(params[:page]).per(@custom_pagination)
    @deleted_data = @deleted.result.page(params[:page]).per(@custom_pagination)

    # Lead names for the filter dropdown and for rendering each row without an
    # N+1 -- `notable` is polymorphic so it cannot be eager-loaded via includes.
    lead_ids = (@model_listing.map(&:notable_id) + @deleted_data.map(&:notable_id)).compact.uniq
    @leads_by_id = Lead.where(id: lead_ids).pluck(:id, :name).to_h
    @leads_for_select = visible_leads.order(:name).pluck(:name, :id)

    @users = User.where(id: visible_notes.distinct.pluck(:assigned_to_id).compact).order(:name)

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

  # GET /notes/1
  def show
    @lead = Lead.find_by(id: @model_object.notable_id)
    @versions = PaperTrail::Version
                .where(item_type: @model_name, item_id: @model_object.id)
                .order(created_at: :desc)
                .limit(20)

    user_ids = @versions.pluck(:whodunnit).uniq.compact
    @user_list = User.where(id: user_ids).pluck(:id, :name).to_h
  end

  # GET /notes/new
  def new
    @model_object = Note.new(notable_type: 'Lead', notable_id: params[:lead_id])
    set_form_collections
  end

  # GET /notes/1/edit
  def edit
    set_form_collections
  end

  # POST /notes
  def create
    @model_object = Note.new(model_object_params)
    @model_object.notable_type = 'Lead'
    @model_object.created_by ||= current_user.id

    begin
      @model_object.save!
      respond_to do |format|
        format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: 'Note was successfully created.' }
        format.json { render :show, status: :created, location: @model_object }
      end
    rescue ActiveRecord::RecordInvalid
      set_form_collections
      respond_to do |format|
        format.js { render :create_error }
        format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_path"), alert: @model_object.errors.full_messages.join(', ') }
      end
    end
  end

  # PATCH/PUT /notes/1
  def update
    @model_object.update!(model_object_params)

    respond_to do |format|
      format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: 'Note was successfully updated.' }
      format.json { render :show, status: :ok, location: @model_object }
    end
  rescue ActiveRecord::RecordInvalid
    set_form_collections
    respond_to do |format|
      format.js { render :update_error }
      format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_path"), alert: @model_object.errors.full_messages.join(', ') }
    end
  end

  # DELETE /notes/1
  #
  # Idempotent on purpose. The row menu fetches this as JS, and crm_scaffold.js
  # falls back to a real form POST if that request is not ok -- so a 404 here
  # (which is what `Note.find` raises once the row is soft-deleted) turns one
  # click into a SECOND, html-format delete. That branch redirects with
  # `notice:`, which stores a flash in the SESSION, and the message then appears
  # on the next page load: delete, refresh, toast. Already-deleted is therefore
  # treated as success rather than as an error.
  def destroy
    @model_object.destroy! unless @model_object.deleted?
    respond_to do |format|
      flash.now[:notice] = 'Note was successfully Deleted.'
      format.js
      format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: 'Note was successfully Deleted.' }
      format.json { render :show, status: :ok, location: @model_object }
    end
  rescue ActiveRecord::RecordInvalid
    respond_to do |format|
      flash.now[:alert] = @model_object.errors.full_messages.join(', ')
      format.js { render :update_error }
      format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_path"), alert: @model_object.errors.full_messages.join(', ') }
    end
  end

  def restore
    @model_object = visible_notes(Note.only_deleted).find(params[:id])
    @model_object.restore!

    respond_to do |format|
      flash.now[:notice] = 'Note was successfully Restored.'
      format.js
      format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: 'Note was successfully Restored.' }
      format.json { render :show, status: :ok, location: @model_object }
    end
  end

  def really_destroy
    @model_object = visible_notes(Note.only_deleted).find(params[:id])
    @model_object.really_destroy!

    respond_to do |format|
      flash.now[:notice] = 'Note was deleted permanently.'
      format.js
      format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: 'Note was deleted permanently.' }
      format.json { render :show, status: :ok, location: @model_object }
    end
  end

  private

  # with_deleted, not Note.find: once acts_as_paranoid is on, the default scope
  # hides soft-deleted rows, so re-issuing a delete for a row that is already
  # gone raises RecordNotFound -> 404 -> crm_scaffold.js falls back to a real
  # form POST -> a session flash that surfaces on the next page load. #destroy
  # treats already-deleted as success, which only works if the record is found
  # in the first place.
  def set_model_object
    @model_object = visible_notes(Note.with_deleted).find(params[:id])
  end

  # The lead notes this user may see. The admin tier (CrmTeamVisibility) sees
  # the whole company; everyone else sees notes assigned to or written by
  # themselves and, for a team lead, their team (User#visible_team_member_ids,
  # the rule the follow-ups listing uses). Every lookup goes through this, so
  # another agent's note 404s by id as well as dropping off the list.
  #
  # base: Note, Note.only_deleted or Note.with_deleted. Taken as an argument
  # rather than chained afterwards because only_deleted / with_deleted work by
  # unscoping deleted_at, which is not safe to do across an OR.
  def visible_notes(base = Note)
    scope = base.for_leads
    return scope if team_admin_tier?

    ids = current_user.visible_team_member_ids
    scope.where(assigned_to_id: ids).or(scope.where(created_by: ids))
  end

  # Lead picker in the filter and the form: only leads this user may see,
  # by the leads listing's own rule.
  def visible_leads
    team_admin_tier? ? Lead.all : get_leads_scope_for_role
  end

  def set_basic_data
    @table_name = 'notes'
    @object_name = 'note'
    @model_name = 'Note'
  end

  def set_form_collections
    @leads_for_select = visible_leads.order(:name).pluck(:name, :id)
    roles_mask = current_user.allowed_to_view_roles_mask_for
    @users = User.where(id: current_user.visible_team_member_ids, roles_mask: roles_mask).order(:name)
  end

  def model_object_params
    params.require(@object_name).permit(:message, :assigned_to_id, :created_by, :notable_id, :code)
  end

  def export_file
    export_data(@model_name.to_s, data: visible_notes)
  end
end
