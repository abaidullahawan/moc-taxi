# A voice note's recording, played on the CRM's lead page, the leads list's
# notes dialog and the note's own page.
#
#   GET /note_audios/:id              inline, for <audio>
#   GET /note_audios/:id?download=1   as a file
#
# Visible to whoever can see the note on the web: anyone who can see its lead
# (LeadsDashboardStats#get_leads_scope_for_role -- admin tier all, staff and
# salesmen their own) or the note itself (NotesController#visible_notes --
# assigned to or written by them or their team). Anything else 404s.
class NoteAudiosController < ApplicationController
  include NoteAudioStreaming

  def show
    note = Note.for_leads.preload(audio_attachment: :blob).find_by(id: params[:id])
    return head(:not_found) unless note&.voice? && visible?(note)

    send_note_audio(note, download: ActiveModel::Type::Boolean.new.cast(params[:download]) == true)
  end

  private

  def visible?(note)
    return true if current_user.super_admin? || current_user.admin? || current_user.developer?
    return true if (current_user.staff? || current_user.salesman?) &&
                   Lead.where(id: note.notable_id, assigned_to_id: current_user.id).exists?

    ids = current_user.visible_team_member_ids
    ids.include?(note.assigned_to_id) || ids.include?(note.created_by)
  end
end
