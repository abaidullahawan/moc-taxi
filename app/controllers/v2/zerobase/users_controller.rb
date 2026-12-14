# frozen_string_literal: true

# Cities Controller
class V2::Zerobase::UsersController < ApplicationController
    include PdfCsvGeneralMethod

    before_action :check_access
    before_action :require_user_manager, only: %i[new create edit update destroy restore really_destroy]
    before_action :set_per_page_pagination, only: %i[index]
    before_action :set_basic_data
    before_action :set_model_object, only: %i[show edit update destroy load_defaults]

    helper_method :company_options_for_user

    # Key for the Companies-pane group that holds users with no company_type,
    # and the params[:company] value #new ignores for it.
    UNASSIGNED_COMPANY = '__none__'

    def index
        ransack_search

        @options_for_select = visible_users
        @options_for_archive_select = visible_users.only_deleted

        # Prepare query with product count using Ransack

        # Same visibility as the All records tab. This used to be the bare
        # User.only_deleted -- and users is one table shared by every company,
        # so a super admin's Archived tab listed (and could restore or
        # permanently delete) every archived user of every other company.
        @deleted = visible_users.only_deleted.ransack(params[:d], search_key: :d)
        # Default sorting if none provided

        @deleted.sorts = 'id asc' if @deleted.sorts.empty? && @deleted.result.any?

        # Paginated item types result
        @model_listing = @q.result.page(params[:page]).per(@custom_pagination)
        @deleted_data = @deleted.result.page(params[:page]).per(@custom_pagination)

        # Fetch templates for CSV and PDF
        @csv_templates = CsvTemplate.where(table_name: @table_name)
        @pdf_templates = PdfTemplate.where(table_name: @table_name)

        @reports = Report.where(report_model: @table_name)



        @deleted_total=@deleted.result.count
        @model_listing_total=@q.result.count

        @companies = company_groups(@q.result)

        # Handle downloads and exports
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

    def ransack_search
        @q = visible_users.ransack(params[:q])
        @q.sorts = 'name asc' if @q.result.count > 0 && @q.sorts.empty?
    end

    # The users this viewer may see and act on (archived ones via .only_deleted).
    # users lives in one database shared by every company, so anything not built
    # on this leaks other companies' accounts. A developer sees everyone.
    def visible_users
        return @model_name.constantize.all if current_user.roles_mask == 1

        roles_mask = if @pos_setting.sys_type == 'Dealer'
                         current_user.dealer_allowed_to_view_roles_mask_for
                     else
                         current_user.allowed_to_view_roles_mask_for
                     end
        @model_name.constantize.where(roles_mask: roles_mask,
                                      created_by_id: current_user.created_by_ids_list_to_view)
    end

    # The Companies pane: every company this user may see, each holding the
    # users filed under it, for the collapsible list on the index page.
    #
    # Every company on company_list is listed, including ones with no users yet,
    # so the pane doubles as the place to start a company's first user. Any
    # company_type found on a user but missing from the list follows it,
    # alphabetically, and users with no company land in a trailing "Unassigned"
    # group (only when there are some).
    #
    # A user with no company_type of their own is filed under their creator's
    # company (the nearest one up the created_by chain), so staff an admin made
    # sit with that admin rather than in "Unassigned". An explicit company_type
    # always wins.
    #
    # Built from the same visibility-scoped, filtered relation as the listing,
    # so the pane never shows a user the table would hide.
    #
    # Returns [{ value:, label:, users: [User] }]; also sets @company_creators
    # ({ id => User }) for the pane's "Created by" column.
    def company_groups(relation)
        # Developer-only: which tenant a user belongs to is platform plumbing,
        # not something the tenant's own admins act on. Returning [] here also
        # keeps the extra query off every non-developer page load.
        return [] unless company_tabs_visible?

        users = relation.reorder(:name).to_a
        @company_creators = creator_chain(users)
        by_company = users.group_by { |user| inherited_company_type(user, @company_creators) }
        labels = company_options_for_user.map { |label, value| [value, label] }.to_h

        values = labels.keys + (by_company.keys.compact - labels.keys).sort
        groups = values.map do |value|
            { value: value, label: labels[value] || value.to_s.titleize, users: by_company[value] || [] }
        end

        if by_company.key?(nil)
            groups << { value: UNASSIGNED_COMPANY, label: 'Unassigned', users: by_company[nil] }
        end

        groups
    end

    # Every creator above these users, keyed by id, loaded a level at a time.
    # with_deleted: an archived admin still created the users under them.
    def creator_chain(users)
        creators = {}
        pending = users.map(&:created_by_id).compact.uniq
        until pending.empty?
            found = User.with_deleted.where(id: pending).to_a
            found.each { |creator| creators[creator.id] = creator }
            pending = found.map(&:created_by_id).compact.uniq - creators.keys
        end
        creators
    end

    # The user's own company_type, else the first one up the created_by chain.
    # `seen` guards against a created_by cycle in bad data.
    def inherited_company_type(user, creators)
        seen = {}
        current = user
        while current && !seen[current.id]
            return current.company_type if current.company_type.present?
            seen[current.id] = true
            current = creators[current.created_by_id]
        end
        nil
    end

    # The Companies tab is developer-only. Everyone else sees the plain listing:
    # "All records | Archived | Reports | …", exactly as before this feature.
    def company_tabs_visible?
        current_user&.developer?
    end

    # [label, company_type] pairs offered on the Companies pane and the form's Company
    # picker. company_switch_options is the navbar's parsed company_list; it
    # filters to POS tenants and always keeps the user's current one.
    #
    # Falls back to the user's own company_type so the picker is never empty for
    # a user whose company_list was never filled in.
    def company_options_for_user
        @company_options_for_user ||= begin
            options = company_switch_options
            if options.blank? && current_user&.company_type.present?
                options = [[current_user.company_type.to_s.titleize, current_user.company_type]]
            end
            options
        end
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
        # The form's "Created by" picker reads @user_list; without this the new
        # page raised NoMethodError on nil.
        @user_list = creator_list
        # Arriving from a company's "Add user" pre-selects that company, so "create a
        # user under this company" is one click rather than a second choice.
        # Anything not on this user's own list is ignored.
        wanted = params[:company].presence
        if wanted.present? && wanted != UNASSIGNED_COMPANY &&
           company_options_for_user.map(&:last).include?(wanted)
            @model_object.company_type = wanted
        end
        @model_object.company_type ||= current_user&.company_type
    end


    def edit
        @user_list = creator_list
    end

    def load_defaults
        respond_to do |format|
            format.js { render :edit } # looks for edit.js.erb
        end
    end

    def create
        attrs = model_object_params
        attrs[:extra_settings] = parse_extra_settings(attrs[:extra_settings]) if attrs.key?(:extra_settings)
        attrs = reject_unassignable_role(attrs)

        @model_object = @model_name.constantize.new(attrs)
        begin
        @model_object.save!
        if @model_object.save
            save_user_ability
            save_user_branches
            save_user_history_limit
        end
        respond_to do |format|
            format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.underscore.humanize} was successfully created." }
            format.json { render :show, status: :created, location: @model_object }
        end
        rescue ActiveRecord::RecordInvalid => e
        respond_to do |format|
            format.js { render :create_error}
            format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_path"), alert: @model_object.errors.full_messages.join(", ") }
        end
        end
    end


    def update    
        params[:user].delete :password if params[:user][:password].blank?

        begin
        attrs = model_object_params
        attrs[:extra_settings] = parse_extra_settings(attrs[:extra_settings]) if attrs.key?(:extra_settings)

        # Self-edit (the sidebar "Profile" entry) may change your details but not
        # your standing: roles_mask and created_by_id are in the permit list, so
        # without this an admin editing their own record could POST roles_mask=2
        # and promote themselves to super admin -- the exact thing
        # require_user_manager exists to prevent.
        if !(current_user&.super_admin? || current_user&.developer? || current_user&.system_operator?) &&
           @model_object.id == current_user&.id
            attrs = attrs.except(:roles_mask, :created_by_id, :can_permit, :company_type, :company_list)
        end
        # Nobody picks their own creator, super admins included: their Profile
        # form offered only themselves under "Created by", so every save set
        # created_by_id to their own id -- a loop that hung the dashboard.
        attrs = attrs.except(:created_by_id) if @model_object.id == current_user&.id
        attrs = reject_unassignable_role(attrs)

        # One write, not three: this used to call update! and then update with
        # the same attributes, and then a third update for extra_settings alone
        # — every save re-running validations, callbacks and a PaperTrail
        # version. update! raises RecordInvalid, which the rescue below already
        # handles.
        @model_object.update!(attrs)

        respond_to do |format|
            save_user_ability
            save_user_branches
            save_user_history_limit
            # Saving your OWN record (the sidebar "Profile" entry) returns to the
            # dashboard: a non-privileged role cannot open the users index, so
            # the usual redirect landed them on "You are not authorized."
            editing_self = @model_object.id == current_user&.id
            done_path = if editing_self && !(current_user&.super_admin? || current_user&.developer? || current_user&.system_operator?)
                            root_path
                        else
                            v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url")
                        end
            format.html { redirect_to done_path, notice: (editing_self ? "Your profile was successfully updated." : "#{@model_name.underscore.humanize} was successfully updated.") }
            format.json { render :show, status: :ok, location: @model_object }
        end
        rescue ActiveRecord::RecordInvalid => e
        respond_to do |format|
            format.js { render :update_error}
            format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_path"), alert: @model_object.errors.full_messages.join(", ") }
        end
        end
    end

    # The branches ticked on the form (none = every branch): only from the
    # branch section, which only managers see and never on their own record.
    def save_user_branches
        return unless params[:user].key?(:branch_ids) && Branch.available?
        return unless current_user&.super_admin? || current_user&.developer?
        return if @model_object.id == current_user&.id

        BranchUser.assign!(@model_object, params[:user][:branch_ids])
    end

    # The sales / purchase history limit picked on the form (HistoryLimits):
    # blank follows the role's, "0" is no limit. Only from the section, which
    # only a super admin sees and never on their own record; a user who always
    # sees everything has none.
    def save_user_history_limit
        return unless params[:user].key?(:history_months) && HistoryLimits.manager?(current_user) && @pos_setting
        return if @model_object.id == current_user&.id || HistoryLimits.exempt?(@model_object)

        HistoryLimits.for(@pos_setting).update_user!(@model_object.id, params[:user][:history_months])
    end

    def save_user_ability
        userAbility = @model_object.user_ability.present? ? @model_object.user_ability : @model_object.build_user_ability
        if params[:user][:user_ability_roles].present?
        params[:user][:user_ability_roles].each do |user_ability|
            userAbility.roles << user_ability
        end
        end
        userAbility.save!
    end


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
        @model_object = visible_users.only_deleted.find(params[:id])
        @model_object.restore!

        respond_to do |format|
            flash.now[:notice] = "#{@model_name.underscore.humanize} was successfully Restored."
            format.js
            format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.underscore.humanize} was successfully Restored." }
            format.json { render :show, status: :ok, location: @model_object }
        end
    end

    def really_destroy
        @model_object = visible_users.only_deleted.find(params[:id])
        @model_object.really_destroy!

        respond_to do |format|
            flash.now[:notice] = "#{@model_name.underscore.humanize} was deleted permanently."
            format.js
            format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.underscore.humanize} was deleted permanently." }
            format.json { render :show, status: :ok, location: @model_object }
        end
    end  

    private

    # Users this user may name as a record's creator. Used by both new and edit.
    # roles_mask bits for the roles that may own a user account. super_admin? is
    # true for system_operator too (see User#super_admin?), so both bits count as
    # "a super admin" here or a system operator would be offered by the app and
    # then rejected by this list.
    SUPER_ADMIN_ROLE_MASKS = [
        User.mask_for(:super_admin),
        User.mask_for(:system_operator)
    ].freeze

    def creator_list
        list = current_user.created_by_ids_list_to_view
        if current_user.admin? or current_user.staff?
            list = User.where(created_by_id: current_user.superAdmin,roles_mask:[4,2,8]).pluck(:id)
        end
        # A developer sees everyone. Without this branch a developer falls through
        # to created_by_ids_list_to_view, which is [] for an account nobody
        # created — so "Created by" rendered with nothing but its placeholder.
        # UsersController#edit (v1) has always had this branch; the v2 port
        # dropped it.
        if current_user.developer?
            list = User.all.pluck(:id)
        end
        if current_user.super_admin?
            list = User.where(created_by_id: current_user.superAdmin,roles_mask:[4,2,8]).pluck(:id)
            list.push(current_user.id)
        else
            list.delete(current_user.id)
        end

        # "Created by" names the account that OWNS the new user, which is only
        # ever a super admin. The branches above widen the list by viewer -- a
        # developer got User.all, which put all 19 salesman "agents" in the
        # picker -- so narrow the result rather than each branch. An empty list
        # here is correct in a tenant with no super admin, not a bug.
        User.where(id: list, roles_mask: SUPER_ADMIN_ROLE_MASKS)
    end


    # Only a super admin (or platform staff) may create or modify user accounts.
    #
    # check_access alone is NOT this rule: it tests the `users` module permission,
    # which is granted to admins and left nil for salesmen -- and a nil
    # can_accessed does not block, so both could reach #create and mint an account
    # with any roles_mask they liked, including another super admin.
    #
    # #index and #show are deliberately not guarded: seeing the team is what the
    # listing is for, and narrowing that is already handled by creator_list /
    # created_by_ids_list_to_view.
    # Drop a roles_mask the Role dropdown does not offer.
    #
    # The form lists only the roles the SIGNED-IN user may assign (see
    # ApplicationHelper#user_role_options: a developer sees all of them, a super
    # admin everything but developer/super_admin, lower roles the admin tier),
    # but roles_mask is mass-assigned from params -- so without this a
    # hand-crafted POST could grant a role above the assigner's own standing.
    # user_role_options defaults to current_user, so this stays in step with the
    # dropdown automatically. The value is dropped rather than rejected: an
    # unchanged roles_mask on an edit leaves the record as it was, and a create
    # fails its own validation.
    #
    # Left alone when the mask already equals the record's current one, so
    # editing a user who legitimately HOLDS a platform role (the super admin
    # editing their own account) does not have it stripped.
    def reject_unassignable_role(attrs)
        posted = attrs[:roles_mask]
        return attrs if posted.blank?
        return attrs if @model_object && @model_object.roles_mask.to_s == posted.to_s

        allowed = view_context.user_role_options.map { |(_label, mask)| mask.to_s }
        return attrs if allowed.include?(posted.to_s)

        attrs.except(:roles_mask)
    end

    def require_user_manager
        return if current_user&.super_admin? || current_user&.developer? ||
                  current_user&.system_operator?

        # Editing your OWN record is not user management -- it is the "Profile"
        # entry every non-privileged role gets in the sidebar under System
        # Settings, which links to edit_..._user_path(current_user). Blocking it
        # outright made Profile unreachable for admins and staff.
        #
        # Scoped to edit/update: a user may change their own details, but not
        # create accounts, and not delete or restore their own login.
        return if %w[edit update].include?(action_name) &&
                  params[:id].to_s == current_user&.id.to_s

        respond_to do |format|
            format.html { redirect_to dashboard_path, alert: 'You are not authorized.' }
            format.json { head :forbidden }
            format.js   { head :forbidden }
        end
    end

    # Use callbacks to share common setup or constraints between actions.
    def set_model_object
        # with_deleted: acts_as_paranoid hides soft-deleted rows, so re-issuing a
        # DELETE for a row that is already gone raised RecordNotFound -> 404 ->
        # crm_scaffold.js fell back to a real form POST, whose html redirect stored a
        # session flash that then appeared on the next page load.
        #
        # Scoped to visible_users so an id from another company 404s. Your own
        # record is outside that scope (nobody "created" a super admin), and is
        # what the sidebar Profile entry edits, so it is let through by id.
        scope = params[:id].to_s == current_user&.id.to_s ? @model_name.constantize : visible_users
        @model_object = scope.with_deleted.find(params[:id])
    end

    def set_basic_data
        @table_name = 'users'
        @object_name = 'user'
        @model_name = 'User'
        @pos_setting = PosSetting.first
        @pos_setting_sys_type = @pos_setting.sys_type.downcase
        @display_name = @pos_setting.display_name
    end

    # Never trust parameters from the scary internet, only allow the white list through.
    def model_object_params
         params.require(:user).permit(
        :name, :user_name, :email, :father_name, :city, :phone, :fax, :company_list, :company_type,
        :address, :roles, :password, :confirm_password, :user_ability_roles, :can_permit, :show_accounts,
        :created_by_id, :email_to, :email_cc, :email_bcc, :roles_mask, :permission_updated, :extra_settings,
        user_permissions_attributes: %i[id can_accessed can_create can_read can_update can_delete can_download_pdf
                                        can_download_csv can_send_email can_import_export is_hidden]
    ).tap { |permitted| sanitize_company_type!(permitted) }
    end

    # company_type names a tenant database, so it is not free text: a posted
    # value is only honoured when it is one of the companies this user may
    # actually pick (their own company_list, via company_switch_options). An
    # unrecognised value is dropped rather than rejected, which leaves the
    # record's existing company untouched instead of failing the save.
    def sanitize_company_type!(permitted)
        return unless permitted.key?(:company_type)

        wanted = permitted[:company_type].to_s
        if wanted.blank?
            permitted[:company_type] = nil
        elsif !company_options_for_user.map(&:last).include?(wanted)
            permitted.delete(:company_type)
        end
    end

    # def send_email_file
    #     EmailJob.perform_later(@q.result.as_json, 'cities/index.pdf.erb', params[:email_value],
    #                             params[:email_choice], params[:subject], params[:body],
    #                             current_user, "Cities-Total-#{@q.result.count}-#{DateTime.now.strftime('%d-%m-%Y-%H-%M')}")
    #     flash[:notice] = if params[:email_value].present?
    #                         "Email has been sent to #{params[:email_value]}"
    #                     else
    #                         "Email has been sent to #{current_user.email}"
    #                     end
    #     redirect_to cities_path
    # end

    def export_file
        export_data("#{@model_name}", data: visible_users)
    end
end