# frozen_string_literal: true

# FollowUps Controller
class FollowUpsController < ApplicationController
  before_action :set_follow_up, only: %i[show edit update destroy is_completed]
  before_action :set_follow_up_users, only: %i[index new show edit create update destroy]
  # GET /follow_ups/1
  # GET /follow_ups/1.json
  def index
    if current_user&.extra_settings.try(:[], 'all_followups').present?
      @q = FollowUp.includes(:assigned_user).order('id desc').ransack(params[:q])
    else
      @q = FollowUp.includes(:assigned_user).where(assigned_to_id: current_user.id).order('id desc').ransack(params[:q])
    end
    @follow_ups = @q.result.page(params[:page])
    @options_for_select = SysUser.all
    @staff = Staff.all
    @follow_up_count = FollowUp.where(created_at: Time.current.all_day).count
    @total_follow_ups = FollowUp.count
  end

  # GET /follow_ups/1
  # GET /follow_ups/1.json
  def show
    respond_to do |format|
      format.js
    end
  end

  # GET /follow_ups/1/edit
  def edit; end

  # POST /followup
  # POST /followup.json
  def new
    if params[:crm_id].present?
      @follow_up = FollowUp.new(reminder_type: "crms", followable_type: 'SysUser', followable_id: params[:crm_id]) 
    elsif params[:lead_id].present?
      @follow_up = FollowUp.new(reminder_type: "leads", followable_type: 'Lead', followable_id: params[:lead_id])
    else
      @follow_up = FollowUp.new
    end
    @staff = Staff.all
  end

  def create
    @staff = Staff.all
    @follow_up = FollowUp.new(follow_up_params)
    respond_to do |format|
      if @follow_up.save
        format.js
        format.html do
          if @follow_up.followable_type == 'Lead'
            pos_setting = PosSetting.last
            sys_type = pos_setting&.sys_type&.downcase || current_user.company_type.downcase
            redirect_to send("v2_#{sys_type}_lead_path", @follow_up.followable_id), notice: 'Follow Up was successfully created.'
          else
            redirect_to crms_path(params[:follow_up][:followable_id].to_i), notice: 'Follow Up was successfully created.'
          end
        end
        format.json { render :show, status: :created, location: @follow_up }
      else
        format.html { render :new }
        format.json { render json: @follow_up.errors, status: :unprocessable_entity }
      end
    end
  end

  # PATCH/PUT /follow_ups/1
  # PATCH/PUT /follow_ups/1.json
  def update
    respond_to do |format|
      if @follow_up.update(follow_up_params)
        format.html { redirect_to get_request_referrer, notice: 'Follow up was successfully updated.' }
        format.json { render :show, status: :ok, location: @follow_up }
      else
        format.html { render :edit }
        format.json { render json: @follow_up.errors, status: :unprocessable_entity }
      end
    end
  end

  # DELETE /follow_ups/1
  # DELETE /follow_ups/1.json
  def destroy
    @follow_up.destroy
    respond_to do |format|
      format.html { redirect_to get_request_referrer, notice: 'Folllow Up was successfully Deleted.' }
      format.json { render :show, status: :ok, location: @follow_up }
    end
  end

  def is_completed
    @follow_up.update(is_complete: !@follow_up.is_complete)
    respond_to do |format|
      format.json { render json: { success: 'Data updated successfully' } }
    end
  end

  private

  # Use callbacks to share common setup or constraints between actions.
  def set_follow_up
    @follow_up = FollowUp.find(params[:id])
    @staff = Staff.all
  end

  def set_follow_up_users
    created_by_ids = current_user.crm_user_list
    @follow_up_gadets = FollowUp.group(:reminder_type).count
    roles_mask = current_user.allowed_to_view_roles_mask_for
    @users = User.where(roles_mask: roles_mask).where(company_type: current_user.superAdmin.company_type)
    puts "-------created_by_ids-------------"
    puts created_by_ids
    puts "--------roles_mask------------"
    puts roles_mask
    puts "--------------------"
  end

  # Never trust parameters from the scary internet, only allow the white list through.
  def follow_up_params
    params.require(:follow_up).permit(:reminder_type, :task_type_id, :priority, :date, :created_by, :comment,
                                      :assigned_to_id, :followable_type, :followable_id)
  end
end
