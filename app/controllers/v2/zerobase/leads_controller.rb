# frozen_string_literal: true

# Leads Controller
class V2::Zerobase::LeadsController < ApplicationController
    include PdfCsvGeneralMethod
    include V2::Pos::CitiesHelper
    include V2::Zerobase::LeadHelper
    include V2::Concerns::LeadsDashboardStats
    include V2::Concerns::LeadBoard

    before_action :check_access
    before_action :set_per_page_pagination, only: %i[index]
    before_action :set_basic_data
    before_action :set_model_object, only: %i[show edit update destroy update_deal_status update_client_status update_assigned_to convert_to_sys_user activity_calendar activity_panel add_activity toggle_follow_up]
    before_action :new_edit_data, only: %i[show new edit create update update_deal_status update_client_status]
    before_action :index_search_data, only: %i[index unassigned_leads lead_killer]

    require 'tempfile'
    require 'csv'

    # What each row of the leads and archived tables (partials/_model_object)
    # reads. Loaded one row at a time they were 3,000 queries for a 500-row
    # page -- the contact lookup a full scan of contacts each -- and the page
    # took 30 s on production (2026-11-17). preload, not includes: a ransack
    # filter on one of these must not turn it into a JOIN, and users is on
    # another database.
    LISTING_PRELOADS = %i[contact lead_status client_status lead_project lead_source assigned_user].freeze

    # The list PDF's layout lives in code, not in each company's pdf_templates
    # row, so every company prints the same columns without a template refresh
    # (as products' EXPORT_PDF_TEMPLATE). See prepare_pdf_export for its data.
    EXPORT_PDF_TEMPLATE = Rails.root.join('app/views/v2/zerobase/leads/pdf/_index_export.html.erb')

    # The list CSV's columns, in code rather than each company's csv_templates
    # row: the seeded row had no phone or email at all, and exported deal
    # type / project / statuses / source as raw ids. A seed fix would reach no
    # existing company (templates are copied per tenant), so the code owns
    # them, as it does EXPORT_PDF_TEMPLATE's. Keys are read with
    # CsvExportService#value_for ("contact.mobile" = lead.contact.mobile).
    EXPORT_CSV_HEADER = {
        'code' => 'Code',
        'name' => 'Name',
        'contact.mobile' => 'Phone',
        'contact.office' => 'Office phone',
        'contact.home' => 'Home phone',
        'contact.email' => 'Email',
        'cnic' => 'CNIC',
        'assigned_user.name' => 'Agent',
        'lead_status.title' => 'Deal status',
        'client_status.title' => 'Client status',
        'lead_project.title' => 'Project',
        'lead_source.title' => 'Source',
        'deal_type.title' => 'Deal type',
        'occupation' => 'Occupation',
        'short_details' => 'Details',
        'created_at' => 'Created at'
    }.freeze

    # GET /leads
    # GET /leads.json
    def index
        
        @options_for_select = get_leads_scope_for_role
        @options_for_archive_select = get_leads_scope_for_role.only_deleted

        # Same role scope as legacy /crms/dashboard (admin sees all; staff/salesman see own)
        @q = get_leads_scope_for_role
            .ransack(params[:q])
        @deleted = @model_name.constantize.only_deleted.ransack(params[:d], search_key: :d)
        # Default sorting if none provided
        @q.sorts = 'created_at desc' if @q.sorts.empty? && @q.result.any?
        @deleted.sorts = 'created_at desc' if @deleted.sorts.empty? && @deleted.result.any?

        # Paginated item types result
        @model_listing = @q.result.page(params[:page]).per(@custom_pagination).preload(*LISTING_PRELOADS)
        @deleted_data = @deleted.result.page(params[:page]).per(@custom_pagination).preload(*LISTING_PRELOADS)
        @lead_duplicates = lead_duplicates_for(@model_listing)
        assign_row_counts(@model_listing, @deleted_data)
        # Fetch templates for CSV and PDF
        @csv_templates = CsvTemplate.where(table_name: @table_name)
        @pdf_templates = PdfTemplate.where(table_name: @table_name)

        @reports = Report.where(report_model: @table_name)

  

        @deleted_total=@deleted.result.count
        @model_listing_total=@q.result.count

        # Handle downloads and exports
        download_leads_csv if request[:csv].present?
        prepare_pdf_export if params[:pdf].present?
        download_pdf_file(table_name: @table_name, method_name: 'index', controller_name: "#{@table_name}_controller",
                          template: File.read(EXPORT_PDF_TEMPLATE)) if params[:pdf].present?
        send_email_file if params[:email].present?
        export_file if params[:export_data].present?
        @company_type = super_admin_company_name
        pdf_paths = export_file_paths(:pdf, "#{@table_name}_controller")
        csv_paths = export_file_paths(:csv, "#{@table_name}_controller")

        @all_files = (pdf_paths + csv_paths)
        .sort_by { |path| File.mtime(path) }
        .reverse
        .map { |path| File.basename(path) }

        assign_leads_dashboard_stats(@q.result)

    end

    def search_lead_names
        render json: { results: json_lead_name_results(get_leads_scope_for_role, params[:term]) }
    end

    def search_archived_lead_names
        # Match index archived listing: @deleted = Lead.only_deleted.ransack(params[:d], search_key: :d) (no get_leads_scope_for_role on @deleted).
        archived_scope = @model_name.constantize.only_deleted
        render json: { results: json_lead_name_results(archived_scope, params[:term]) }
    end

    def search_agent_names
        render json: { results: json_agent_name_results(params[:term]) }
    end

    # The code the new-lead form shows while the name is typed.
    def next_code
        render json: { code: @model_name.constantize.generate_code(params[:name]) }
    end

    # GET /leads/check_duplicate.json?mobile=&email=&id=
    # Leads already holding this mobile (last 10 digits) or email, for the
    # warning under the lead form's contact fields. id: the lead being edited.
    def check_duplicate
        leads = LeadDuplicates.existing(mobile: params[:mobile], email: params[:email], except_id: params[:id].presence,
                                        visible_ids: get_leads_scope_for_role)
        render json: { existing_leads: existing_leads_json(leads) }
    end



    # GET /leads/1
    # GET /leads/1.json
    def show
        @versions = PaperTrail::Version
            .where(item_type: @model_name, item_id: @model_object.id)
            .order(created_at: :desc)
            .limit(20)

        user_ids = @versions.pluck(:whodunnit).uniq.compact
        users = User.where(id: user_ids).pluck(:id, :name)
        @user_list = users.to_h
        @lead_duplicates = lead_duplicates_for([@model_object])
    end

    # GET /leads/:id/activity_calendar.json?calendar_year=&calendar_month=
    def activity_calendar
      payload = V2::Analytics::LeadActivityCalendarPayload.call(
        lead: @model_object,
        request_params: params
      )
      respond_to do |format|
        format.json { render json: payload }
      end
    end

    # GET /leads/new
    def new
        @model_object = @model_name.constantize.new
        # The board's "+" on a column opens the form with that status picked.
        @model_object.lead_status_id = params[:lead_status_id] if params[:lead_status_id].present?
        # A new lead starts assigned to whoever is creating it.
        @model_object.assigned_to_id = current_user.id
        @model_object.build_contact
        @model_object.notes.build
        @model_object.follow_ups.build
    end

    # GET /leads/1/edit
    def edit
        
    end

    # POST /leads
    # POST /leads.json
    def create
        @model_object = @model_name.constantize.new(model_object_params)
        # The form's code is a preview; if another lead took it meanwhile,
        # save with the next free one instead of failing on uniqueness.
        @model_object.code = nil if @model_object.code.present? && @model_name.constantize.with_deleted.exists?(code: @model_object.code)

        # A lead typed in by hand used to be saved whatever was already there,
        # so the same visitor was entered twice at an expo (two staff, or one
        # person saving again after a slow save). LeadIntake has always merged
        # repeats; this is the hand-typed path's equivalent.
        @existing_leads = existing_leads_for(@model_object)
        if (saved = resubmitted_lead(@model_object, @existing_leads))
            # The same form posted again (Save pressed twice, a retry after a
            # slow connection, Back + Save): keep the lead already saved.
            @model_object = saved
            respond_to do |format|
                format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{saved.name} was already saved, so it was not added again." }
                format.json { render :show, status: :ok, location: @model_object }
            end
            return
        end
        if @existing_leads.any? && params[:confirm_duplicate] != '1'
            respond_to do |format|
                format.html do
                    flash.now[:alert] = "This mobile number or email is already a lead. Check the lead below, or tick \"Save as a new lead anyway\"."
                    render :new, status: :unprocessable_entity
                end
                format.json { render json: { errors: ['This mobile number or email is already a lead.'], existing_leads: existing_leads_json(@existing_leads) }, status: :unprocessable_entity }
            end
            return
        end

        begin
            @model_object.save!
            respond_to do |format|
                format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.underscore.humanize} was successfully created." }
                format.json { render :show, status: :created, location: @model_object }
            end
        rescue ActiveRecord::RecordInvalid
            respond_to do |format|
                format.js { render :create_error, status: :unprocessable_entity }
                format.html do
                    flash.now[:alert] = combined_lead_error_messages(@model_object)
                    render :new, status: :unprocessable_entity
                end
                format.json { render json: { errors: combined_lead_error_message_list(@model_object) }, status: :unprocessable_entity }
            end
        rescue ActiveRecord::InvalidForeignKey
            respond_to do |format|
                format.js { render :create_error, status: :unprocessable_entity }
                format.html do
                    flash.now[:alert] = "Could not save: related record (deal type, project, user, or status) is missing or invalid. Re-check each dropdown, or clear assignment."
                    render :new, status: :unprocessable_entity
                end
                format.json { render json: { errors: [invalid_foreign_key_message] }, status: :unprocessable_entity }
            end
        end
    end

    # PATCH/PUT /leads/1
    # PATCH/PUT /leads/1.json
    def update    
        params_hash = model_object_params.to_h
        # Merge cms_data if it comes as nested parameters
        if params[:lead] && params[:lead][:cms_data].is_a?(ActionController::Parameters)
            existing_cms_data = @model_object.cms_data || {}
            new_cms_data = params[:lead][:cms_data].to_unsafe_h
            params_hash[:cms_data] = existing_cms_data.merge(new_cms_data)
        end

        begin
        @model_object.update!(params_hash)
        
        respond_to do |format|
            format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.underscore.humanize} was successfully updated." }
            format.json { render :show, status: :ok, location: @model_object }
        end
        rescue ActiveRecord::RecordInvalid
            respond_to do |format|
                format.js { render :update_error, status: :unprocessable_entity }
                format.html do
                    flash.now[:alert] = combined_lead_error_messages(@model_object)
                    render :edit, status: :unprocessable_entity
                end
                format.json { render json: { errors: combined_lead_error_message_list(@model_object) }, status: :unprocessable_entity }
            end
        end
    end

    # DELETE /leads/1
    # DELETE /leads/1.json
    def destroy
        begin
            @model_object.destroy! unless @model_object.deleted?
            respond_to do |format|
                flash.now[:notice] = "#{@model_name.underscore.humanize} was successfully Deleted."
                format.js
                format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.underscore.humanize} was successfully Deleted." }
                format.json { render :show, status: :ok, location: @model_object }
            end
        rescue ActiveRecord::RecordInvalid => e
            respond_to do |format|
                flash.now[:alert] = @model_object.errors.full_messages.join(", ")
                format.js { render :update_error}
                format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_path"), alert: @model_object.errors.full_messages.join(", ") }
            end
        end
    end  

    def restore
        @model_object = get_leads_scope_for_role.only_deleted.find(params[:id])
        @model_object.restore!

        respond_to do |format|
            flash.now[:notice] = "#{@model_name.underscore.humanize} was successfully Restored."
            format.js
            format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.underscore.humanize} was successfully Restored." }
            format.json { render :show, status: :ok, location: @model_object }
        end
    end

    def really_destroy
        @model_object = get_leads_scope_for_role.only_deleted.find(params[:id])
        @model_object.really_destroy!

        respond_to do |format|
            flash.now[:notice] = "#{@model_name.underscore.humanize} was deleted permanently."
            format.js
            format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.underscore.humanize} was deleted permanently." }
            format.json { render :show, status: :ok, location: @model_object }
        end
    end

    def unassigned_leads
        render_preset_listing(get_leads_scope_for_role.where(assigned_to_id: nil))
    end

    # GET /leads/lead_killer -- leads nobody has worked: no deal status
    # (lead_status_id) and no lead status (client_status_id, the "Status"
    # column). Same listing as Unassigned, narrowed by its own scope.
    def lead_killer
        render_preset_listing(get_leads_scope_for_role.where(lead_status_id: nil, client_status_id: nil))
    end

    def update_deal_status
        if @model_object.update(lead_status_id: params[:lead_status_id])
            respond_to do |format|
                format.js { render js: "location.reload();" }
                format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_lead_path", @model_object), notice: 'Deal status updated successfully.' }
            end
        else
            respond_to do |format|
                format.js { render js: "alert('Error updating deal status');" }
                format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_lead_path", @model_object), alert: 'Error updating deal status.' }
            end
        end
    end

    def update_client_status
        if @model_object.update(client_status_id: params[:client_status_id])
            respond_to do |format|
                format.js { render js: "location.reload();" }
                format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_lead_path", @model_object), notice: 'Client status updated successfully.' }
            end
        else
            respond_to do |format|
                format.js { render js: "alert('Error updating client status');" }
                format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_lead_path", @model_object), alert: 'Error updating client status.' }
            end
        end
    end

    # --- Follow-up / note popup on the leads list ----------------------------
    # The row's follow-up and note chips open a dialog with the lead's history
    # and a composer. These three actions back it; each goes through
    # set_model_object, so a lead outside the viewer's role scope 404s.

    # GET leads/:id/activity_panel?kind=follow_ups|notes -> the dialog body.
    def activity_panel
        render_activity_panel(activity_kind)
    end

    # POST leads/:id/add_activity  kind=follow_ups|notes
    # Saves one follow-up or note on this lead and answers with the refreshed
    # panel, plus the new count in a header so the row's chip can update.
    def add_activity
        kind = activity_kind
        return head(:forbidden) unless can_add_lead_activity?

        assignee_id = params[:assigned_to_id].presence&.to_i
        # Only someone in this company (the same list the Agent column offers).
        assignee_id = current_user.id unless assignee_id && assignable_agent_users.exists?(id: assignee_id)

        record =
            if kind == 'notes'
                @model_object.notes.build(message: params[:message].to_s.strip,
                                          assigned_to_id: assignee_id,
                                          created_by: current_user.id)
            else
                @model_object.follow_ups.build(reminder_type: 'leads',
                                               task_type_id: params[:task_type_id].presence,
                                               priority: params[:priority].presence,
                                               date: params[:date].presence,
                                               comment: params[:comment].to_s.strip.presence,
                                               assigned_to_id: assignee_id,
                                               created_by: current_user.id)
            end

        errors = activity_errors(kind, record)
        if errors.empty? && record.save
            render_activity_panel(kind, saved: true)
        else
            errors |= record.errors.full_messages
            render_activity_panel(kind, errors: errors, draft: record, status: :unprocessable_entity)
        end
    end

    # PATCH leads/:id/toggle_follow_up  follow_up_id=
    # Ticks a follow-up done (or undone). Found through this lead, unlike the
    # global /is_completed, so only the lead's own follow-ups can be touched.
    def toggle_follow_up
        return head(:forbidden) unless can_add_lead_activity?

        follow_up = @model_object.follow_ups.find(params[:follow_up_id])
        follow_up.update(is_complete: !follow_up.is_complete)
        render json: { id: follow_up.id, is_complete: follow_up.is_complete }
    end

    def update_assigned_to
        if @model_object.update(assigned_to_id: params[:assigned_to_id])
            respond_to do |format|
                format.js { render js: "location.reload();" }
                format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_path"), notice: 'Agent assigned successfully.' }
            end
        else
            respond_to do |format|
                format.js { render js: "alert('Error assigning agent');" }
                format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_path"), alert: 'Error assigning agent.' }
            end
        end
    end

    # POST /v2/:sys_type/leads/bulk_update_status
    #
    # The toolbar's Deal status / Client status bulk actions. Both write one
    # column on the selected leads, so they share an action and differ only in
    # params[:field].
    #
    # The column names do NOT match the labels and never have: the index filter
    # labels lead_status_id "Deal status" and client_status_id "Client status",
    # and the single-row endpoints agree (update_deal_status writes
    # lead_status_id). Keep the labels here tied to the filter's wording so bulk
    # and filter mean the same thing.
    BULK_STATUS_FIELDS = {
        'deal_status' => { column: :lead_status_id, model: LeadStatus, label: 'Deal status' },
        'client_status' => { column: :client_status_id, model: ClientStatus, label: 'Client status' },
        # Not a status, but the same shape (one belongs_to column set on the
        # selection), so the toolbar's Assign project rides this action too.
        'project' => { column: :lead_project_id, model: LeadProject, label: 'Project' }
    }.freeze

    def bulk_update_status
        # Mirrors the can_edit_lead_assignment? helper that gates the toolbar and
        # the inline row pickers. Spelled out rather than called: that helper
        # lives in ApplicationHelper, so it is view-only here.
        unless current_user.admin? || current_user.super_admin? ||
               current_user.staff? || current_user.developer?
            render json: { status: 'error', message: 'You do not have permission to update lead statuses.' }, status: :forbidden
            return
        end

        field = BULK_STATUS_FIELDS[params[:field].to_s]
        unless field
            render json: { status: 'error', message: 'Unknown status field.' }, status: :unprocessable_entity
            return
        end

        if params[:ids].blank?
            render json: { status: 'error', message: 'Please select at least one lead.' }, status: :unprocessable_entity
            return
        end

        if params[:status_id].blank?
            render json: { status: 'error', message: "Please select a #{field[:label].downcase}." }, status: :unprocessable_entity
            return
        end

        status = field[:model].find_by(id: params[:status_id])
        unless status
            render json: { status: 'error', message: "Invalid #{field[:label].downcase} selected." }, status: :unprocessable_entity
            return
        end

        ids = Array(params[:ids]).map(&:to_i).uniq.reject { |id| id <= 0 }
        # Scoped by role, so a salesman cannot restatus a lead that is not theirs
        # by posting someone else's ids.
        scope = get_leads_scope_for_role.where(id: ids)
        updated_count = 0

        Lead.transaction do
            scope.find_each do |lead|
                lead.update!(field[:column] => status.id)
                updated_count += 1
            end
        end

        if updated_count.zero?
            render json: { status: 'error', message: 'No matching leads could be updated. Select leads from your list and try again.' }, status: :unprocessable_entity
            return
        end

        render json: {
            status: 'ok',
            message: "#{field[:label]} set to #{status.title} for #{updated_count} lead(s).",
            updated_count: updated_count
        }
    rescue ActiveRecord::RecordInvalid => e
        Rails.logger.error("Bulk status update failed: #{e.class} - #{e.message}")
        render json: { status: 'error', message: e.record.errors.full_messages.join(', ') }, status: :unprocessable_entity
    rescue StandardError => e
        Rails.logger.error("Bulk status update failed: #{e.class} - #{e.message}")
        render json: { status: 'error', message: "An error occurred while updating statuses: #{e.message}" }, status: :internal_server_error
    end

    # POST /v2/:sys_type/leads/bulk_assign_agent
    def bulk_assign_agent
        # Same four roles as can_edit_lead_assignment? (view-only helper, so it
        # is spelled out here). developer? was missing, which 403'd the very
        # users the toolbar now offers the action to.
        unless current_user.admin? || current_user.super_admin? ||
               current_user.staff? || current_user.developer?
            render json: { status: 'error', message: 'You do not have permission to assign agents.' }, status: :forbidden
            return
        end

        if params[:ids].blank?
            render json: { status: 'error', message: 'Please select at least one lead.' }, status: :unprocessable_entity
            return
        end

        if params[:agent_id].blank?
            render json: { status: 'error', message: 'Please select an agent.' }, status: :unprocessable_entity
            return
        end

        agent = User.find_by(id: params[:agent_id])
        unless agent && assignable_agent_users.exists?(id: agent.id)
            render json: { status: 'error', message: 'Invalid agent selected.' }, status: :unprocessable_entity
            return
        end

        ids = Array(params[:ids]).map(&:to_i).uniq.reject { |id| id <= 0 }
        scope = get_leads_scope_for_role.where(id: ids)
        updated_count = 0

        Lead.transaction do
            scope.find_each do |lead|
                lead.update!(assigned_to_id: agent.id)
                updated_count += 1
            end
        end

        if updated_count.zero?
            render json: { status: 'error', message: 'No matching leads could be updated. Select leads from your list and try again.' }, status: :unprocessable_entity
            return
        end

        render json: {
            status: 'ok',
            message: "#{updated_count} lead(s) successfully assigned to #{agent.name}.",
            agent_name: agent.name,
            updated_count: updated_count
        }
    rescue ActiveRecord::RecordInvalid => e
        Rails.logger.error("Bulk assign agent failed: #{e.class} - #{e.message}")
        render json: { status: 'error', message: e.record.errors.full_messages.join(', ') }, status: :unprocessable_entity
    rescue StandardError => e
        Rails.logger.error("Bulk assign agent failed: #{e.class} - #{e.message}")
        render json: { status: 'error', message: "An error occurred while assigning agents: #{e.message}" }, status: :internal_server_error
    end

    # POST /v2/:sys_type/leads/auto_assign
    # Distributes leads across the selected pool's members using the pool's rule
    # (round_robin or random). Targets selected leads (params[:ids]) when present,
    # otherwise all unassigned leads in the current user's scope.
    def auto_assign
        # Same pair that manages pools (PoolsController#require_pool_manager).
        unless current_user.super_admin? || current_user.developer?
            render json: { status: 'error', message: 'You do not have permission to auto-assign leads.' }, status: :forbidden
            return
        end

        pool = Pool.active.find_by(id: params[:pool_id])
        unless pool
            render json: { status: 'error', message: 'Please select an active pool.' }, status: :unprocessable_entity
            return
        end

        # Restrict to members that are real, active users on the User connection
        # (pool members live in the central users DB). This also guarantees each
        # assignee is valid, so we can safely skip Lead validations below.
        member_ids = User.where(id: pool.member_ids).order(:id).pluck(:id)
        if member_ids.blank?
            render json: { status: 'error', message: "Pool \"#{pool.name}\" has no valid members to assign leads to." }, status: :unprocessable_entity
            return
        end

        scope = get_leads_scope_for_role
        ids = Array(params[:ids]).map(&:to_i).uniq.reject { |id| id <= 0 }
        leads = (ids.present? ? scope.where(id: ids) : scope.where(assigned_to_id: nil)).order(:id).to_a

        if leads.empty?
            render json: { status: 'error', message: 'No leads available to assign. Select leads or ensure there are unassigned leads.' }, status: :unprocessable_entity
            return
        end

        assigned_count = 0
        Lead.transaction do
            leads.each do |lead|
                # Reuse the pool's distribution logic so manual batch assignment and
                # per-lead auto-assignment-on-arrival share the same round-robin cursor.
                assignee_id = pool.next_assignee_id
                next if assignee_id.blank?

                lead.assigned_to_id = assignee_id
                # Only the assignment changes; skip validations so unrelated legacy
                # data issues (e.g. duplicate lead codes) don't block assignment.
                # Callbacks/paper_trail still run, preserving the audit trail.
                lead.save!(validate: false)
                assigned_count += 1
            end
        end

        render json: {
            status: 'ok',
            message: "#{assigned_count} lead(s) auto-assigned across #{member_ids.size} member(s) of \"#{pool.name}\" using #{pool.rule.titleize}.",
            updated_count: assigned_count
        }
    rescue ActiveRecord::RecordInvalid => e
        Rails.logger.error("Auto assign failed: #{e.class} - #{e.message}")
        render json: { status: 'error', message: e.record.errors.full_messages.join(', ') }, status: :unprocessable_entity
    rescue StandardError => e
        Rails.logger.error("Auto assign failed: #{e.class} - #{e.message}")
        render json: { status: 'error', message: "An error occurred while auto-assigning leads: #{e.message}" }, status: :internal_server_error
    end

    def convert_to_sys_user
        lead = @model_object
        
        # Get default user_type
        user_type = UserType.first
        
        # Generate unique code if not present
        code = lead.code.presence || generate_unique_code_for_lead(lead.name)
        
        # Create SysUser from Lead data
        sys_user = SysUser.new(
            name: lead.name,
            code: code,
            user_type_id: user_type&.id,
            status: :Active,
            for_crms: true,
            cnic: lead.cnic,
            occupation: lead.occupation,
            father: lead.father,
            ntn: lead.ntn,
            nom_name: lead.nom_name,
            nom_father: lead.nom_father,
            nom_cnic: lead.nom_cnic,
            nom_relation: lead.nom_relation,
            cms_data: lead.cms_data || {}
        )
        
        # Copy contact information if exists
        if lead.contact.present?
            sys_user.build_contact(
                email: lead.contact.email,
                mobile: lead.contact.mobile,
                home: lead.contact.home,
                office: lead.contact.office,
                fax: lead.contact.fax,
                address: lead.contact.address,
                permanent_address: lead.contact.permanent_address,
                city_id: lead.contact.city_id,
                country_id: lead.contact.country_id,
                comment: lead.contact.comment
            )
        end
        
        # Copy profile image if exists
        if lead.profile_image.attached?
            sys_user.profile_image.attach(lead.profile_image.blob)
        end
        
        if sys_user.save
            respond_to do |format|
                format.html { redirect_to request.referrer || v2_route("v2_#{@pos_setting_sys_type_downcase}_lead_path", lead), notice: 'Lead was successfully converted to User.' }
                format.json { render json: { status: 'success', message: 'Lead was successfully converted to User.', sys_user_id: sys_user.id } }
            end
        else
            respond_to do |format|
                format.html { redirect_to request.referrer || v2_route("v2_#{@pos_setting_sys_type_downcase}_lead_path", lead), alert: "Error converting lead: #{sys_user.errors.full_messages.join(', ')}" }
                format.json { render json: { status: 'error', message: sys_user.errors.full_messages.join(', ') }, status: :unprocessable_entity }
            end
        end
    end

    private

    # The index page over a fixed subset of leads (Unassigned, Lead Killer):
    # the user's own filters apply on top of `scope`, the KPI tiles count within
    # it, and the exports go out from the same subset.
    def render_preset_listing(scope)
        @leads_scope = scope

        # Set up options for select (same as index)
        @options_for_select = get_leads_scope_for_role
        @options_for_archive_select = get_leads_scope_for_role.only_deleted
        
        # Apply ransack search
        @q = @leads_scope.order('id desc').ransack(params[:q])
        @deleted = @model_name.constantize.only_deleted.ransack(params[:d], search_key: :d)
        
        # Default sorting if none provided
        @q.sorts = 'id asc' if @q.sorts.empty? && @q.result.any?
        @deleted.sorts = 'id asc' if @deleted.sorts.empty? && @deleted.result.any?
        
        # Pagination settings
        @custom_pagination = params[:limit].present? ? params[:limit] : 25
        if @pos_setting&.custom_pagination.present? &&
           @pos_setting.custom_pagination['leads'].present?
            @custom_pagination = @pos_setting.custom_pagination['leads']
        end

        @model_listing = @q.result.page(params[:page]).per(@custom_pagination).preload(*LISTING_PRELOADS)
        @deleted_data = @deleted.result.page(params[:page]).per(@custom_pagination).preload(*LISTING_PRELOADS)
        @lead_duplicates = lead_duplicates_for(@model_listing)
        assign_row_counts(@model_listing, @deleted_data)

        # Set totals
        @deleted_total = @deleted.result.count
        @model_listing_total = @q.result.count
        
        # Fetch templates for CSV and PDF
        @csv_templates = CsvTemplate.where(table_name: @table_name)
        @pdf_templates = PdfTemplate.where(table_name: @table_name)
        @reports = Report.where(report_model: @table_name)
        
        # Set up file paths
        @company_type = super_admin_company_name
        pdf_paths = export_file_paths(:pdf, "#{@table_name}_controller")
        csv_paths = export_file_paths(:csv, "#{@table_name}_controller")
        
        @all_files = (pdf_paths + csv_paths)
            .sort_by { |path| File.mtime(path) }
            .reverse
            .map { |path| File.basename(path) }
        
        # Handle downloads and exports
        download_leads_csv if request[:csv].present?
        prepare_pdf_export if params[:pdf].present?
        download_pdf_file(table_name: @table_name, method_name: 'index', controller_name: "#{@table_name}_controller",
                          template: File.read(EXPORT_PDF_TEMPLATE)) if params[:pdf].present?
        send_email_file if params[:email].present?
        export_file if params[:export_data].present?
        # An export has already redirected back to the page.
        return if performed?

        assign_leads_dashboard_stats(@q.result, overall: @leads_scope)

        render 'index'
    end


    # The list PDF prints what the leads table shows: the mobile and email from
    # the contact, the agent, and the titles of the status / project / source /
    # deal lookups. A bare as_json carries only their *_id columns, so the
    # template's columns all came out blank.
    # The list CSV's columns live in code, as the PDF's do (EXPORT_CSV_HEADER).
    def download_leads_csv
        @csv_export_preload = %i[contact lead_status client_status lead_project lead_source deal_type assigned_user]
        download_csv_file(table_name: @table_name, method_name: 'index', controller_name: "#{@table_name}_controller",
                          header: EXPORT_CSV_HEADER)
    end

    def prepare_pdf_export
        @pdf_export_preload = %i[contact lead_status client_status lead_project lead_source assigned_user]
        @pdf_export_as_json_options = {
            methods: %i[short_details],
            include: {
                contact: { only: %i[mobile office home email] },
                assigned_user: { only: %i[name] },
                client_status: { only: %i[title] },
                lead_status: { only: %i[title] },
                lead_project: { only: %i[title] },
                lead_source: { only: %i[title] }
            }
        }
    end

    def invalid_foreign_key_message
        "Related record (deal type, project, user, or status) is missing or invalid. Re-check each field."
    end

    def combined_lead_error_message_list(lead)
        msgs = lead.errors.full_messages
        c = lead.contact
        if c && c.errors.any?
            msgs += c.errors.full_messages.map { |m| "Contact #{m}" }
        end
        lead.notes.reject(&:marked_for_destruction?).each do |n|
            msgs += n.errors.full_messages.map { |m| "Note #{m}" } if n.errors.any?
        end
        lead.follow_ups.reject(&:marked_for_destruction?).each do |f|
            msgs += f.errors.full_messages.map { |m| "Follow-up #{m}" } if f.errors.any?
        end
        msgs = msgs.compact.uniq
        return msgs if msgs.any?

        ["Could not save lead (validation failed)."]
    end

    def combined_lead_error_messages(lead)
        combined_lead_error_message_list(lead).join(", ")
    end

    # Use callbacks to share common setup or constraints between actions.
    def set_model_object
        # with_deleted: acts_as_paranoid hides soft-deleted rows, so re-issuing a
        # DELETE for a row that is already gone raised RecordNotFound -> 404 ->
        # crm_scaffold.js fell back to a real form POST, whose html redirect stored a
        # session flash that then appeared on the next page load.
        # Through the role scope, so a lead this user cannot list also 404s by
        # id — staff and salesmen were able to open, edit and delete any lead
        # by typing its URL.
        @model_object = get_leads_scope_for_role.with_deleted.find(params[:id])
    end

    def set_basic_data
        @table_name = 'leads'
        @object_name = 'lead'
        @model_name = 'Lead'
    end

    def new_edit_data
        @deal_types = DealType.all
        @lead_projects = LeadProject.all
        @lead_statuses = LeadStatus.all
        @client_statuses = ClientStatus.all
        @lead_sources = LeadSource.all
        @cities = City.all
        @countries = Country.all
        @users = assignable_agent_users_for_leads_index
        # The logged-in user may fall outside the agent list (the fallback
        # branch above); keep them pickable so the new-lead default shows.
        @users = (@users.to_a | [current_user]).sort_by { |u| u.name.to_s.downcase } unless @users.exists?(id: current_user.id)
        @pos_setting = PosSetting.last
    end

    # Never trust parameters from the scary internet, only allow the white list through.
    def model_object_params
        params.require(@object_name).permit(
            :code,
            :cnic,
            :name,
            :status,
            :occupation,
            :ntn,
            :father,
            :nom_name,
            :nom_father,
            :nom_cnic,
            :nom_relation,
            :deal_type_id,
            :lead_project_id,
            :assigned_to_id,
            :lead_status_id,
            :client_status_id,
            :lead_source_id,
            :profile_image,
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
                permanent_address
                date_of_birth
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

    def send_email_file
        EmailJob.perform_later(@q.result.as_json, "#{@table_name}/index.pdf.erb", params[:email_value],
                                params[:email_choice], params[:subject], params[:body],
                                current_user, "#{@model_name}-Total-#{@q.result.count}-#{DateTime.now.strftime('%d-%m-%Y-%H-%M')}")
        flash[:notice] = if params[:email_value].present?
                            "Email has been sent to #{params[:email_value]}"
                        else
                            "Email has been sent to #{current_user.email}"
                        end
        redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_path")
    end

    # Lead has no ImportMapping row, so the generic export_data wrote an empty
    # file. LeadCsv writes the columns its import reads back.
    def export_file
        send_data LeadCsv.generate(get_leads_scope_for_role),
                  type: 'text/csv; charset=utf-8; header=present',
                  disposition: "attachment; filename=leads_#{Time.zone.today}.csv"
    end

    def index_search_data
        @options_for_select = get_leads_scope_for_role
        @assignable_agents = assignable_agent_users_for_leads_index
        @auto_assign_pools = Pool.active.order(:name)
        agent_scope = assignable_agent_users

        q_lead_ids = Array(params.dig(:q, :id_in)).compact.reject(&:blank?).map(&:to_i)
        @leads_id_in_options = get_leads_scope_for_role.where(id: q_lead_ids).order(:name).pluck(:name, :id)

        d_lead_ids = Array(params.dig(:d, :id_in)).compact.reject(&:blank?).map(&:to_i)
        @archived_leads_id_in_options = @model_name.constantize.only_deleted.where(id: d_lead_ids).order(:name).pluck(:name, :id)

        q_agent_ids = Array(params.dig(:q, :assigned_to_id_in)).compact.reject(&:blank?).map(&:to_i)
        @agents_assigned_q_options = agent_scope.where(id: q_agent_ids).order(:name).pluck(:name, :id)

        d_agent_ids = Array(params.dig(:d, :assigned_to_id_in)).compact.reject(&:blank?).map(&:to_i)
        @agents_assigned_d_options = agent_scope.where(id: d_agent_ids).order(:name).pluck(:name, :id)

        @all_plot_sizes = @model_name.constantize.pluck(:ntn).uniq.compact
        @user_types = UserType.all
        @user_groups = UserGroup.all
        @pos_setting = PosSetting.last
        
        # Get data from related tables instead of pos_setting
        @lead_projects = LeadProject.all
        @client_statuses = ClientStatus.all
        @lead_statuses = LeadStatus.all
        @lead_sources = LeadSource.all
        
        # For backward compatibility - provide arrays of titles (downcased) for cms_data searches
        @project_name = @lead_projects.pluck(:title).map(&:downcase)
        @client_status = @client_statuses.pluck(:title).map(&:downcase)
        @deal_stat = @lead_statuses.pluck(:title).map(&:downcase)
        @source = @lead_sources.pluck(:title).map(&:downcase)
        
        # For client_type and category, still use pos_setting if they exist
        @client_type = get_setting('client_type')
        @category = get_setting('category')
    end 

    # The follow-up and note counts on each row (partials/_model_object), for
    # the leads on the two tables' current pages only. They were counted for
    # every lead in the company on each load and grouped, to show 25 of them.
    def assign_row_counts(*pages)
        # An export queues a job and redirects; no rows are drawn.
        return if request[:csv].present? || request.format.csv? || params[:pdf].present?

        ids = pages.flat_map { |page| page.map(&:id) }.uniq
        @total_followups = FollowUp.where(followable_type: @model_name, followable_id: ids).group(:followable_id).count
        @total_notes = Note.where(notable_type: @model_name, notable_id: ids).group(:notable_id).count
    end

    # Leads on this page that came in more than once (LeadDuplicates), for the
    # row highlight and its popup. Best-effort: the list must render even if
    # the lookup fails.
    def lead_duplicates_for(leads)
        return {} if request.format.csv? || params[:pdf].present?

        LeadDuplicates.for(leads, visible_ids: get_leads_scope_for_role)
    rescue StandardError => e
        Rails.logger.error("[LeadDuplicates] #{e.class}: #{e.message}")
        {}
    end

    # A repeat post of the same form within this window, by the same user, with
    # the same name and number, is the same lead (see #create).
    RESUBMIT_WINDOW = 10.minutes

    # Leads already holding the new lead's mobile or email (LeadDuplicates.existing).
    def existing_leads_for(lead)
        contact = lead.contact
        return [] unless contact

        LeadDuplicates.existing(mobile: contact.mobile, email: contact.email, visible_ids: get_leads_scope_for_role)
    end

    # The lead this same user saved a moment ago from the same form, or nil.
    # Name and number must both match, so a second visitor sharing a family
    # phone is not swallowed; whodunnit must be the user, so two staff entering
    # the same visitor still get the duplicate warning instead.
    def resubmitted_lead(lead, existing)
        name = lead.name.to_s.squish.downcase
        return if name.blank?

        recent = existing.select do |e|
            e.created_at && e.created_at > RESUBMIT_WINDOW.ago && e.name.to_s.squish.downcase == name
        end
        return if recent.empty?

        mine = PaperTrail::Version.where(item_type: 'Lead', item_id: recent.map(&:id), event: 'create',
                                         whodunnit: current_user.id.to_s).pluck(:item_id)
        id = recent.map(&:id).find { |i| mine.include?(i) }
        id && Lead.find_by(id: id)
    end

    def existing_leads_json(leads)
        sys = @pos_setting_sys_type_downcase
        leads.map do |e|
            { id: e.id, name: e.name, agent: e.agent, added_on: e.created_at&.strftime('%d %b %Y, %I:%M %p'),
              url: (e.visible ? v2_route("v2_#{sys}_lead_path", e.id) : nil) }
        end
    end

    def get_setting(setting_name)
        @pos_setting&.extra_settings&.dig(setting_name)&.map(&:downcase) || []
    end

    def json_lead_name_results(scope, term)
        term = term.to_s.strip
        return [] if term.blank?

        pattern = "%#{ActiveRecord::Base.sanitize_sql_like(term)}%"
        scope
            .where(Lead.arel_table[:name].matches(pattern))
            .order(:name)
            .limit(50)
            .pluck(:id, :name)
            .map { |id, name| { id: id, text: name } }
    end

    def json_agent_name_results(term)
        term = term.to_s.strip
        rows = json_sys_user_staff_agent_name_results(term)
        return rows if rows.any?

        json_user_agent_name_results(term)
    end

    def json_user_agent_name_results(term)
        scope = assignable_agent_users
        if term.present?
            pattern = "%#{ActiveRecord::Base.sanitize_sql_like(term)}%"
            scope = scope.where(User.arel_table[:name].matches(pattern))
        end
        scope.order(:name).limit(100).pluck(:id, :name).map { |id, name| { id: id, text: name } }
    end

    # SysUser staff (default DB / POS) as display names; `id` remains app User#id for Lead#assigned_to_id.
    def sys_user_staff_base_scope
        su_table = SysUser.arel_table
        SysUser.excluding_core_seeds
            .where(for_crms: [false, nil])
            .where(status: :active)
            .order(su_table[:name])
    end

    def json_sys_user_staff_agent_name_results(term)
        scope = sys_user_staff_base_scope
        if term.present?
            su_table = SysUser.arel_table
            pattern = "%#{ActiveRecord::Base.sanitize_sql_like(term)}%"
            scope = scope.where(su_table[:name].matches(pattern))
        end
        scope.limit(100).to_a.filter_map do |su|
            uid = resolve_user_id_for_agent_name(su.name)
            next unless uid

            { id: uid, text: su.name }
        end.uniq { |h| h[:id] }
    end

    def resolve_user_id_for_agent_name(name)
        n = name.to_s.strip
        return if n.blank?

        # Only ever resolve to someone in this company: users is shared by every
        # company, so a bare name match could hand a lead to another tenant's user.
        scope = assignable_agent_users
        u = scope.find_by(name: n)
        return u.id if u
        scope.where("LOWER(TRIM(name)) = ?", n.downcase).first&.id
    end

    # Who a lead may be assigned to: the people in the current company.
    #
    # users is one table shared by every company, so this must never be a bare
    # company_type match: when the viewer's company_type is NULL (most admins
    # and staff are filed only through created_by) `company_type = NULL`
    # became `IS NULL` and listed every unfiled user of every company.
    # company_member_ids resolves the company through the super admin and
    # returns just the viewer when there is none; visible_team_member_ids adds
    # the viewer's own created_by / reporting tree, which is theirs by
    # definition.
    def assignable_agent_users
        @assignable_agent_users ||= User.where(
            id: (current_user.company_member_ids | current_user.visible_team_member_ids)
        )
    end

    def assignable_agent_users_for_leads_index
        base = assignable_agent_users.order(:name)
        return base if base.exists?

        ids = sys_user_staff_base_scope.limit(200).pluck(:name)
            .map { |n| resolve_user_id_for_agent_name(n) }
            .compact
            .uniq
        return User.none if ids.blank?

        User.where(id: ids).order(:name)
    end

    def agents_scope_for_filter
        assignable_agent_users
    end

    def activity_kind
        params[:kind].to_s == 'notes' ? 'notes' : 'follow_ups'
    end

    # Same rule as the Add buttons on the lead's own page (can?(:add, :all)).
    def can_add_lead_activity?
        can?(:add, :all)
    end

    # The forms' required fields, checked here because the models accept blanks.
    def activity_errors(kind, record)
        if kind == 'notes'
            record.message.blank? ? ['Write a note first.'] : []
        else
            errs = []
            errs << 'Choose a task type.' if record.task_type_id.blank?
            errs << 'Choose a priority.' if record.priority.blank?
            errs << 'Pick a date and time.' if record.date.blank?
            errs
        end
    end

    def render_activity_panel(kind, saved: false, errors: [], draft: nil, status: :ok)
        items = kind == 'notes' ? @model_object.notes.includes(:assigned_user, :user).with_attached_audio
                                : @model_object.follow_ups.includes(:assigned_user, :user, :task_type)
        items = items.order(id: :desc).to_a
        response.set_header('X-Activity-Count', items.size.to_s)
        render partial: 'v2/zerobase/leads/partials/activity_panel',
               status: status,
               locals: { lead: @model_object, kind: kind, items: items, saved: saved,
                         errors: errors, draft: draft, can_add: can_add_lead_activity?,
                         agents: assignable_agent_users.order(:name).to_a }
    end

end

