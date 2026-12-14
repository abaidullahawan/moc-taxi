# frozen_string_literal: true

# New company: creates a tenant company, its database and its first
# super-admin user. Manage company (edit/update/destroy): renames it, moves or
# repoints its database, edits its owner's login, or deletes it (ManagedCompany,
# TenantRemover). Developer only -- unlike the subscription screens it sits
# beside, which the System Operator role may use too: it writes
# config/database.yml and creates and drops databases on the server.
class SystemOperator::CompaniesController < ApplicationController
  before_action :require_developer
  before_action :load_tenant_key, only: %i[show retry_build]

  # GET /system_operator/companies -- Developer Tools > Company Management.
  # The search is a plain GET form, filtered here (CompanyDirectory).
  def index
    @q = params[:q].to_s.strip
    @companies = CompanyDirectory.rows(query: @q)
    @total = @q.present? ? CompanyDirectory.rows.size : @companies.size
  end

  # GET /system_operator/companies/new
  def new
    @company = NewCompany.new
  end

  # POST /system_operator/companies
  def create
    @company = NewCompany.new(company_params)
    if @company.provision!(current_user)
      redirect_to system_operator_company_path(@company.company_type),
                  notice: "Creating #{@company.name}. This page updates as each step finishes."
    else
      render :new, status: :unprocessable_entity
    end
  end

  # GET /system_operator/companies/:company_type(.json)
  def show
    @status = TenantProvisioner::Status.read(@tenant_key)
    raise ActiveRecord::RecordNotFound, "No company build for #{@tenant_key}" unless @status

    if TenantProvisioner::Status.stalled?(@status)
      @status = TenantProvisioner::Status.update(
        @tenant_key, state: 'failed',
                       error: 'The Sidekiq worker stopped in the middle of the build (restarted or killed). Retry resumes it.'
      )
    end
    @log = TenantProvisioner::Status.log_tail(@tenant_key) if @status['state'] == 'failed'
    @waiting_for_worker = TenantProvisioner::Status.waiting_for_worker?(@status)

    respond_to do |format|
      format.html
      format.json do
        render json: @status.slice('state', 'step', 'done_steps', 'notes', 'error')
                            .merge('waiting_for_worker' => @waiting_for_worker)
      end
    end
  end

  # GET /system_operator/companies/:company_type/edit -- Manage company
  def edit
    @company = ManagedCompany.find(params[:company_type])
  end

  # PATCH /system_operator/companies/:company_type
  def update
    @company = ManagedCompany.find(params[:company_type])
    if @company.update(manage_params)
      done = @company.changes_made.presence
      redirect_to edit_system_operator_company_path(@company.company_type),
                  notice: done ? "Saved: #{done.join('; ')}." : 'Nothing to change.'
    else
      render :edit, status: :unprocessable_entity
    end
  end

  # DELETE /system_operator/companies/:company_type
  # The key has to be typed back, and the company you are signed in to cannot
  # be deleted (you would be deleted with it, or left in a missing database).
  def destroy
    @company = ManagedCompany.find(params[:company_type])
    key = @company.key

    if params[:confirm_key].to_s.strip != key
      @company.errors.add(:base, "Type the company key \"#{key}\" to confirm the delete.")
      return render :edit, status: :unprocessable_entity
    end
    if current_user.company_type.to_s == key
      @company.errors.add(:base, 'You are signed in to this company. Switch to another company before deleting it.')
      return render :edit, status: :unprocessable_entity
    end

    notes = TenantRemover.new(key, drop_database: params[:drop_database] == '1').run!
    redirect_to system_operator_companies_path, notice: "Deleted #{key}: #{notes.presence&.join('; ') || 'nothing was left to remove'}."
  rescue TenantRemover::Error, TenantRegistry::Error, ActiveRecord::StatementInvalid => e
    Rails.logger.error("[TenantRemover] #{key}: #{e.class}: #{e.message}")
    @company&.errors&.add(:base, "Delete stopped: #{e.message}. Every step is safe to repeat, so fix the cause and delete again.")
    render :edit, status: :unprocessable_entity
  end

  # POST /system_operator/companies/:company_type/retry_build
  def retry_build
    status = TenantProvisioner::Status.read(@tenant_key)
    if status&.dig('state') == 'failed'
      TenantProvisioner.start!(@tenant_key)
      redirect_to system_operator_company_path(@tenant_key), notice: 'Retrying from the step that failed.'
    else
      redirect_to system_operator_company_path(@tenant_key), alert: 'Only a failed build can be retried.'
    end
  end

  private

  def require_developer
    return if current_user&.developer?

    redirect_to root_path, alert: 'Only a developer can create or manage companies.'
  end

  def load_tenant_key
    @tenant_key = params[:company_type].to_s
    raise ActiveRecord::RecordNotFound unless @tenant_key.match?(TenantRegistry::KEY_FORMAT)
  end

  def manage_params
    params.require(:managed_company).permit(:name, :display_name, :sys_type, :company_type, :database, :database_mode,
                                            :owner_name, :owner_user_name, :owner_email, :owner_password)
  end

  def company_params
    params.require(:new_company).permit(:name, :company_type, :sys_type, :owner_name, :owner_user_name,
                                        :owner_email, :owner_password, :add_to_switcher)
  end
end
