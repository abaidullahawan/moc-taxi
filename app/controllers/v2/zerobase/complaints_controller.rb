# frozen_string_literal: true

# Platform-level complaints (central DB), exposed under each V2 company namespace.
class V2::Zerobase::ComplaintsController < ApplicationController
  helper ComplaintsHelper

  before_action :check_access
  before_action :set_basic_data
  before_action :set_per_page_pagination, only: %i[index]
  before_action :set_complaint, only: %i[show edit update destroy]
  before_action :authorize_developer!, only: %i[edit update destroy]
  before_action :authorize_show!, only: %i[show]

  def index
    scope = complaints_scope
    @status_counts = scope.group(:status).count
    @q = scope.ransack(params[:q])
    @q.sorts = 'id desc' if @q.result.count.positive? && @q.sorts.empty?
    if @pos_setting&.custom_pagination.present? && @pos_setting.custom_pagination['complaints'].present?
      @custom_pagination = @pos_setting.custom_pagination['complaints']
    end
    @complaints = @q.result(distinct: true).includes(:user, :responded_by).page(params[:page]).per(@custom_pagination)
    @model_listing_total = @q.result.count
  end

  def show
    @status_counts = complaints_scope.group(:status).count
    @complaint_responses = @complaint.complaint_responses.includes(:user)
  end

  def new
    @complaint = Complaint.new
  end

  def edit
    @complaint_responses = @complaint.complaint_responses.includes(:user)
  end

  def create
    @complaint = Complaint.new(create_complaint_params)
    @complaint.user = current_user
    @complaint.status = 'open'
    @complaint.company_type = current_company_type_for_complaint

    respond_to do |format|
      if @complaint.save
        format.html { redirect_to complaints_index_path, notice: 'Complaint was successfully submitted.' }
        format.json { render :show, status: :created, location: @complaint }
      else
        format.html { render :new, status: :unprocessable_entity }
        format.json { render json: @complaint.errors, status: :unprocessable_entity }
      end
    end
  end

  def update
    attrs = update_complaint_params
    new_response = attrs.delete(:developer_response)

    respond_to do |format|
      begin
        Complaint.transaction do
          raise ActiveRecord::RecordInvalid, @complaint unless @complaint.update(attrs)

          @complaint.add_developer_response!(body: new_response, responder: current_user) if new_response.present?
        end

        format.html { redirect_to complaint_show_path(@complaint), notice: 'Complaint was successfully updated.' }
        format.json { render :show, status: :ok, location: @complaint }
      rescue ActiveRecord::RecordInvalid
        @complaint_responses = @complaint.complaint_responses.includes(:user)
        format.html { render :edit, status: :unprocessable_entity }
        format.json { render json: @complaint.errors, status: :unprocessable_entity }
      end
    end
  end

  def destroy
    @complaint.destroy
    respond_to do |format|
      format.html { redirect_to complaints_index_path, notice: 'Complaint was successfully deleted.' }
      format.json { head :no_content }
    end
  end

  private

  def set_basic_data
    @table_name = 'complaints'
    @object_name = 'complaint'
    @model_name = 'Complaint'
  end

  def set_complaint
    @complaint = Complaint.find(params[:id])
  end

  def complaints_scope
    if current_user.developer?
      Complaint.all
    elsif current_user.super_admin?
      company = current_company_type_for_complaint
      if company.present?
        Complaint.where(company_type: [company, nil, ''])
      else
        Complaint.all
      end
    else
      Complaint.where(user_id: current_user.id)
    end
  end

  def current_company_type_for_complaint
    RequestStore.store[:company_type].presence ||
      current_user&.superAdmin&.company_type.presence ||
      current_user&.company_type.presence
  end

  def authorize_developer!
    return if current_user.developer?

    redirect_to complaints_index_path, alert: 'You are not authorized.'
  end

  def authorize_show!
    return if current_user.developer?
    return if current_user.super_admin?
    return if @complaint.user_id == current_user.id

    redirect_to complaints_index_path, alert: 'You are not authorized.'
  end

  def create_complaint_params
    params.require(:complaint).permit(:title, :description, :priority, :category, :attachment)
  end

  def update_complaint_params
    params.require(:complaint).permit(:status, :developer_response)
  end

  def complaints_index_path
    send("v2_#{@pos_setting_sys_type_downcase}_complaints_path")
  end

  def complaint_show_path(complaint)
    send("v2_#{@pos_setting_sys_type_downcase}_complaint_path", complaint)
  end
end
