# frozen_string_literal: true

class V2::Zerobase::ContractsController < ApplicationController
  include PdfCsvGeneralMethod
  include V2::Pos::CitiesHelper
  include V2::Zerobase::DmsRoutesHelper

  helper_method :contracts_search_url, :contracts_index_path_for, :contract_filtered_tab_url

  # Listing scopes for the index tabs. A contracts register is read by state —
  # what is live, what is about to lapse, what already has — so these sit
  # alongside "All records" rather than making the user build the same filter by
  # hand every time. EXPIRING_WITHIN matches the contract summary's near-term
  # window so the two screens agree on what "expiring" means.
  EXPIRING_WITHIN = 30

  before_action :check_access
  before_action :set_per_page_pagination, only: %i[index]
  before_action :set_basic_data
  before_action :set_contractable_from_parent, only: %i[index new create]
  before_action :set_contractable_party_options, only: %i[new create edit update]
  before_action :set_contract_types, only: %i[index new create edit update]
  before_action :set_model_object, only: %i[show edit update destroy add_version]

  require 'tempfile'
  require 'csv'

  def index
    unscoped_active = active_list_scope.order(created_at: :desc)
    # Counts come off the filtered-but-untabbed scope, so each tab's badge says
    # how many rows that tab would show given the current search — not how many
    # exist overall, which would contradict the table under it.
    @contract_tab_counts = contract_tab_counts(unscoped_active)
    @model_listing_all_total = unscoped_active.count

    active = apply_tab_scope(unscoped_active)
    @options_for_select = unscoped_active.limit(3000)
    @options_for_archive_select = deleted_list_scope.order(created_at: :desc)

    @q = active.ransack(params[:q])
    @deleted = deleted_list_scope.ransack(params[:d], search_key: :d)

    @q.sorts = 'id desc' if @q.sorts.empty? && @q.result.any?
    @deleted.sorts = 'id desc' if @deleted.sorts.empty? && @deleted.result.any?

    @model_listing = @q.result.page(params[:page]).per(@custom_pagination)
    @deleted_data = @deleted.result.page(params[:page]).per(@custom_pagination)

    @csv_templates = CsvTemplate.where(table_name: @table_name)
    @pdf_templates = PdfTemplate.where(table_name: @table_name)
    @reports = Report.where(report_model: @table_name)

    @deleted_total = @deleted.result.count
    @model_listing_total = @q.result.count

    if params[:pdf].present?
      @pdf_export_as_json_options = { methods: %i[party_a_caption party_b_caption] }
    end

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

  def show
    @contract_versions = @model_object.contract_versions.order(:position, :id)
    @versions = PaperTrail::Version
                .where(item_id: @model_object.id, item_type: [@model_name, 'Contract'])
                .order(created_at: :desc)
                .limit(20)

    user_ids = @versions.pluck(:whodunnit).uniq.compact
    users = User.where(id: user_ids).pluck(:id, :name)
    @user_list = users.to_h
  end

  def new
    @model_object = @model_name.constantize.new(contractable: @contractable)
  end

  def edit; end

  def create
    @model_object = @model_name.constantize.new(model_object_params_for_assignment)
    @model_object.created_by_id = current_user.id
    assign_contractable!(@model_object)
    assign_party_b!(@model_object)

    if @model_object.errors.any?
      respond_to do |format|
        format.html { render :new }
        format.js { render :create_error }
      end
      return
    end

    begin
      @model_object.save!
      respond_to do |format|
        format.html { redirect_to redirect_after_save(@model_object), notice: "#{@model_name.constantize.model_name.human} was successfully created." }
        format.json { render :show, status: :created, location: @model_object }
      end
    rescue ActiveRecord::RecordInvalid
      respond_to do |format|
        format.js { render :create_error }
        format.html { render :new }
      end
    end
  end

  def update
    @model_object.assign_attributes(model_object_params_for_assignment)
    assign_party_b!(@model_object)
    if @model_object.errors.any?
      respond_to do |format|
        format.js { render :update_error }
        format.html { render :edit }
      end
      return
    end

    begin
      @model_object.save!
      respond_to do |format|
        format.html { redirect_to v2_dms_contract_path(@model_object), notice: "#{@model_name.constantize.model_name.human} was successfully updated." }
        format.json { render :show, status: :ok, location: @model_object }
      end
    rescue ActiveRecord::RecordInvalid
      respond_to do |format|
        format.js { render :update_error }
        format.html { render :edit }
      end
    end
  end

  def destroy
    begin
      @model_object.destroy! unless @model_object.deleted?
      respond_to do |format|
        flash.now[:notice] = "#{@model_name.constantize.model_name.human} was successfully deleted."
        format.js
        format.html { redirect_to redirect_after_destroy, notice: "#{@model_name.constantize.model_name.human} was successfully deleted." }
        format.json { render :show, status: :ok, location: @model_object }
      end
    rescue ActiveRecord::RecordInvalid
      respond_to do |format|
        flash.now[:alert] = @model_object.errors.full_messages.join(', ')
        format.js { render :update_error }
        format.html { redirect_to redirect_after_destroy, alert: @model_object.errors.full_messages.join(', ') }
      end
    end
  end

  def restore
    @model_object = @model_name.constantize.only_deleted.find(params[:id])
    @model_object.restore!

    respond_to do |format|
      flash.now[:notice] = "#{@model_name.constantize.model_name.human} was successfully restored."
      format.js
      format.html { redirect_to contracts_index_path_for(@model_object), notice: "#{@model_name.constantize.model_name.human} was successfully restored." }
      format.json { render :show, status: :ok, location: @model_object }
    end
  end

  def really_destroy
    @model_object = @model_name.constantize.only_deleted.find(params[:id])
    target = contracts_index_path_for(@model_object)
    @model_object.really_destroy!

    respond_to do |format|
      flash.now[:notice] = "#{@model_name.constantize.model_name.human} was permanently deleted."
      format.js
      format.html { redirect_to target, notice: "#{@model_name.constantize.model_name.human} was permanently deleted." }
      format.json { head :no_content }
    end
  end

  def add_version
    file = params[:file]
    unless file.present?
      redirect_to v2_dms_contract_path(@model_object), alert: 'Choose a file.' and return
    end

    next_pos = @model_object.contract_versions.maximum(:position).to_i + 1
    version = @model_object.contract_versions.build(position: next_pos, created_by_id: current_user.id)
    version.file.attach(file)
    if version.save
      @model_object.document.attach(version.file.blob)
      redirect_to v2_dms_contract_path(@model_object), notice: 'New version uploaded.'
    else
      redirect_to v2_dms_contract_path(@model_object), alert: version.errors.full_messages.to_sentence
    end
  end

  private

  def set_basic_data
    @table_name = 'contracts'
    @object_name = 'contract'
    @model_name = 'Contract'
    @i18n_model_segment = 'dmscontract'
  end

  def set_contract_types
    @contract_types = ContractType.ordered
  end

  def set_contractable_party_options
    @contractable_party_options = build_contractable_party_options
  end

  def build_contractable_party_options
    created_by_ids = current_user.created_by_ids_list_to_view
    roles_mask = current_user.allowed_to_view_roles_mask_for
    users = User.where(roles_mask: roles_mask)
                .where('company_type=? or created_by_id=?', current_user.company_type, created_by_ids)
                .order(Arel.sql('COALESCE(name, user_name)'), :id)

    user_rows = users.pluck(:id, :name, :user_name).map do |id, name, user_name|
      parts = [name.presence, user_name.presence].compact
      label = parts.any? ? parts.join(' — ') : "##{id}"
      { 'id' => id, 'label' => label }
    end

    sys_user_rows = SysUser.order(:name, :code, :id).pluck(:id, :code, :name).map do |id, code, name|
      parts = [code.presence, name.presence].compact
      label = parts.any? ? parts.join(' — ') : "##{id}"
      { 'id' => id, 'label' => label }
    end

    staff_rows = Staff.order(:name, :code, :id).pluck(:id, :code, :name).map do |id, code, name|
      parts = [code.presence, name.presence].compact
      label = parts.any? ? parts.join(' — ') : "##{id}"
      { 'id' => id, 'label' => label }
    end

    {
      'User' => user_rows,
      'SysUser' => sys_user_rows,
      'Staff' => staff_rows
    }
  end

  def set_model_object
    # with_deleted: acts_as_paranoid hides soft-deleted rows, so re-issuing a
    # DELETE for a row that is already gone raised RecordNotFound -> 404 ->
    # crm_scaffold.js fell back to a real form POST, whose html redirect stored a
    # session flash that then appeared on the next page load.
    @model_object = @model_name.constantize.with_deleted.find(params[:id])
  end

  def set_contractable_from_parent
    if params[:sys_user_id].present?
      @contractable = SysUser.find(params[:sys_user_id])
    elsif params[:staff_id].present?
      @contractable = Staff.find(params[:staff_id])
    end
  end

  def active_list_scope
    scope = if @contractable
              @model_name.constantize.involving(@contractable)
            else
              @model_name.constantize.all
            end
    scope = scope.includes(:contract_type, :contractable, :party_b)
    apply_list_filters(scope)
  end

  def deleted_list_scope
    scope = @model_name.constantize.only_deleted
    if @contractable
      scope = scope.where(
        '(contractable_type = ? AND contractable_id = ?) OR (party_b_type = ? AND party_b_id = ?)',
        @contractable.class.name, @contractable.id, @contractable.class.name, @contractable.id
      )
    end
    scope = scope.includes(:contract_type, :contractable, :party_b)
    apply_list_filters(scope)
  end

  def apply_list_filters(scope)
    scope = scope.where(status: params[:status]) if params[:status].present? && Contract.statuses.key?(params[:status])
    scope = scope.where(contract_type_id: params[:contract_type_id]) if params[:contract_type_id].present?
    if params[:expiring_within].present? && params[:expiring_within].to_i.positive?
      scope = scope.expiring_within_days(params[:expiring_within].to_i)
    end
    scope
  end

  # The five listing tabs. Applied on top of apply_list_filters, so a tab
  # narrows whatever the search form already selected rather than replacing it.
  def apply_tab_scope(scope, tab = params[:tab])
    today = Time.zone.today

    case tab.to_s
    when 'active'   then scope.where(status: :active)
    when 'draft'    then scope.where(status: :draft)
    # Live contracts inside the renewal window. Excludes anything already past
    # its date — that is the "Expired" tab's job, and a row cannot be both.
    when 'expiring'
      scope.where(status: %i[active draft])
           .where.not(expires_on: nil)
           .where(expires_on: today..(today + EXPIRING_WITHIN))
    # Expired by STATUS or by DATE. Status alone would miss contracts whose
    # expiry has passed but whose status was never synced — the same gap the
    # contract summary reports as "lapsed but still active".
    when 'expired'
      scope.where(status: :expired)
           .or(scope.where.not(expires_on: nil).where(expires_on: ...today))
    else scope
    end
  end

  def contract_tab_counts(base)
    today = Time.zone.today

    {
      active: base.where(status: :active).count,
      expiring: base.where(status: %i[active draft])
                    .where.not(expires_on: nil)
                    .where(expires_on: today..(today + EXPIRING_WITHIN)).count,
      expired: base.where(status: :expired)
                   .or(base.where.not(expires_on: nil).where(expires_on: ...today)).count,
      draft: base.where(status: :draft).count
    }
  end

  # Preserves the search params when switching listing tabs, so a filtered view
  # survives the jump rather than silently resetting.
  def contract_filtered_tab_url(tab_key)
    query = params.permit(:limit, :status, :contract_type_id, :expiring_within,
                          :sys_user_id, :staff_id, :tab, q: {}, d: {}).to_h.symbolize_keys
    query[:page] = 1
    if tab_key.to_s == 'search'
      query.delete(:tab)
    else
      query[:tab] = tab_key.to_s
    end
    contracts_search_url_with(query)
  end

  # contracts_search_url already picks the right route for the sys-user /
  # staff-scoped variants; this adds the query on top of whichever it returns.
  def contracts_search_url_with(query)
    if @contractable.is_a?(SysUser)
      v2_dms_sys_user_contracts_path(@contractable, query)
    elsif @contractable.is_a?(Staff)
      v2_dms_staff_contracts_path(@contractable, query)
    else
      v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_path", query)
    end
  end

  def model_object_params
    params.require(:contract).permit(
      :contract_type_id, :title, :reference_code, :status,
      :effective_on, :expires_on, :notes, :document,
      :contractable_type, :contractable_id,
      :party_b_type, :party_b_id
    )
  end

  # Party B is applied only in assign_party_b! so blank strings from the form / Chosen
  # cannot clear polymorphic columns before the explicit assignment runs.
  def model_object_params_for_assignment
    model_object_params.except(:party_b_type, :party_b_id)
  end

  def assign_contractable!(contract)
    return if contract.contractable.present?

    if @contractable
      contract.contractable = @contractable
      return
    end

    type = params.dig(:contract, :contractable_type).to_s
    id = params.dig(:contract, :contractable_id).to_s
    klass = Contract.contractable_class_for_param(type)
    unless klass && id.match?(/\A\d+\z/)
      contract.errors.add(:base, 'Invalid party selection')
      return
    end

    record = klass.find_by(id: id)
    unless record
      contract.errors.add(:base, 'Party not found')
      return
    end

    contract.contractable = record
  end

  def assign_party_b!(contract)
    party_params = model_object_params.slice(:party_b_type, :party_b_id)
    if party_params.empty?
      return if contract.persisted?

      contract.errors.add(:base, 'Invalid party B selection')
      return
    end

    type = party_params[:party_b_type].to_s.strip
    id = party_params[:party_b_id].to_s.strip
    klass = Contract.contractable_class_for_param(type)
    unless klass && id.match?(/\A\d+\z/)
      contract.errors.add(:base, 'Invalid party B selection')
      return
    end

    record = klass.find_by(id: id)
    unless record
      contract.errors.add(:base, 'Party B not found')
      return
    end

    contract.party_b = record
  end

  def redirect_after_save(contract)
    if params[:sys_user_id].present?
      v2_route("v2_#{@pos_setting_sys_type_downcase}_sys_user_path", params[:sys_user_id])
    elsif params[:staff_id].present?
      v2_route("v2_#{@pos_setting_sys_type_downcase}_staff_path", params[:staff_id])
    else
      v2_dms_contract_path(contract)
    end
  end

  def redirect_after_destroy
    contracts_index_path_for(@model_object)
  end

  def contracts_index_path_for(contract)
    case contract.contractable_type
    when 'SysUser'
      v2_route("v2_#{@pos_setting_sys_type_downcase}_sys_user_contracts_path", contract.contractable_id)
    when 'Staff'
      v2_route("v2_#{@pos_setting_sys_type_downcase}_staff_contracts_path", contract.contractable_id)
    else
      v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_path")
    end
  end

  def contracts_search_url
    if @contractable.is_a?(SysUser)
      v2_dms_sys_user_contracts_path(@contractable)
    elsif @contractable.is_a?(Staff)
      v2_dms_staff_contracts_path(@contractable)
    else
      v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_path")
    end
  end

  def export_file
    export_data(@model_name.to_s)
  end
end