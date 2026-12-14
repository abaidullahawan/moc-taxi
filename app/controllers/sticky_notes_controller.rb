class StickyNotesController < ApplicationController
  before_action :check_access

  def index
    @sticky_notes = StickyNote.where(user_id: current_user.id)
    return unless current_user.super_admin?

    @sticky_notes = StickyNote.all
  end

  def create
    @sticky_note = StickyNote.new(title: 'Title', content: '', x_pos: 16, y_pos: 16,
                                  color_code: '#feff9c', height: 180, width: 260,
                                  user_id: current_user.id)
    if @sticky_note.save
      render json: { status: :success, data: @sticky_note }
    else
      render json: { status: :error, error: @sticky_note.errors.full_messages }, status: :unprocessable_entity
    end
  end

  def update
    @sticky_note = StickyNote.find(params[:id])
    @sticky_note.update(sticky_note_params)
  end

  def destroy
    @sticky_note = StickyNote.find(params[:id])
    @sticky_note.destroy
  end

  private

  def sticky_note_params
    params.permit(:title, :content, :x_pos, :y_pos, :color_code, :height, :width, :user_id)
  end
end
