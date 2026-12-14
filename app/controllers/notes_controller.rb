# frozen_string_literal: true

# Cities Controller
class NotesController < ApplicationController
  # POST /notes
  # POST /notes.json
  def new
    if params[:lead_id].present?
      @note = Note.new(notable_type: 'Lead', notable_id: params[:lead_id])
    else
      @note = Note.new
    end
    @staff = Staff.all
    created_by_ids = current_user.created_by_ids_list_to_view
    roles_mask = current_user.allowed_to_view_roles_mask_for
    @users = User.where(roles_mask: roles_mask).where('company_type=? or created_by_id=?',current_user.company_type,created_by_ids)
  end

  def create
    @note = Note.new(note_params)
    respond_to do |format|
      if @note.save
        format.js
        format.html do
          if @note.notable_type == 'Lead'
            pos_setting = PosSetting.last
            sys_type = pos_setting&.sys_type&.downcase || current_user.company_type.downcase
            redirect_to send("v2_#{sys_type}_lead_path", @note.notable_id), notice: 'Note was successfully created.'
          else
            redirect_to crms_path(params[:note][:notable_id].to_i), notice: 'Note was successfully created.'
          end
        end
        format.json { render :show, status: :created, location: @note }
      else
        format.html { render :new }
        format.json { render json: @note.errors, status: :unprocessable_entity }
      end
    end
  end

  private

  # Use callbacks to share common setup or constraints between actions.

  # Never trust parameters from the scary internet, only allow the white list through.
  def note_params
    params.require(:note).permit(:message, :assigned_to_id, :created_by, :notable_type, :notable_id)
  end
end
