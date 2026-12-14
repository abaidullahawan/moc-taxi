module Api
  # Notes on a lead: text notes and voice notes. Callers log in via
  # POST /api/auth/login and send the token.
  #
  #   GET  /api/leads/:lead_id/notes                 the lead's notes, newest first
  #   GET  /api/leads/:lead_id/notes?updated_since=  only notes added or edited since then
  #   POST /api/leads/:lead_id/notes                 add a note (text, voice, or both)
  #   GET  /api/leads/:lead_id/notes/:id/audio       a voice note's recording
  #   DELETE /api/leads/:lead_id/notes/:id           delete (archive) a note
  #   GET  /api/notes?updated_since= | ?cursor=      notes added, edited or deleted on
  #                                                  any lead the user can see, oldest
  #                                                  change first (ApiChangeFeed)
  #
  # Adding a note takes an Idempotency-Key (ApiIdempotency).
  #
  # The same notes the CRM's lead page lists, so a note added on the web shows
  # here and one added here shows on the web, under the user who added it.
  #
  # Who may do what, as on the web:
  #   read   -- anyone who can see the lead (ApiLeadAccess#lead_scope);
  #   add    -- can?(:add, :all), the rule behind the lead page's Add note button;
  #   delete -- the Notes module's Delete permission (user_permissions
  #             module 'notes', can_delete), as on the CRM's Notes page; the
  #             admin tier always. index answers can_delete so the app can
  #             hide the button.
  # Editing notes stays on the web (the CRM's Notes page).
  #
  # Voice notes: POST as multipart/form-data with the recording in `audio`
  # (Note::AUDIO_TYPES, at most Note::AUDIO_MAX_BYTES), optionally a
  # `duration_seconds` and a `message` to go with it. The reply's audio.url
  # streams it with the same token; players that cannot send headers can
  # append ?access_token=<token>.
  class LeadNotesApiController < ApplicationController
    include ApiTokenAuthenticatable
    include ApiLeadAccess
    include NoteAudioStreaming
    include ApiIdempotency
    include ApiChangeFeed
    api_token_auth only: %i[index create audio destroy feed]

    before_action :require_lead_access!
    before_action :set_lead, except: %i[feed]
    idempotent only: %i[create]

    DEFAULT_PER_PAGE = 50
    MAX_PER_PAGE = 200
    MAX_MESSAGE_LENGTH = 10_000

    # GET /api/leads/:lead_id/notes
    def index
      per_page = params[:per_page].to_i
      per_page = DEFAULT_PER_PAGE if per_page <= 0
      per_page = [per_page, MAX_PER_PAGE].min
      page = [params[:page].to_i, 1].max

      scope = @lead.notes
      if params[:updated_since].present?
        since = parse_time(params[:updated_since])
        return render json: { message: 'updated_since must be an ISO 8601 time.' }, status: :bad_request unless since

        scope = scope.where('notes.updated_at >= ?', since)
      end

      rows = scope.preload(:user, :assigned_user, audio_attachment: :blob)
                  .order(created_at: :desc, id: :desc)
                  .offset((page - 1) * per_page)
                  .limit(per_page + 1)
                  .to_a
      has_more = rows.size > per_page
      rows = rows.first(per_page)

      render json: {
        lead_id: @lead.id,
        notes: rows.map { |note| note_json(note) },
        page: page,
        has_more: has_more,
        total: scope.count,
        can_delete: can_delete?
      }
    end

    # GET /api/notes?updated_since=ISO | ?cursor=...
    # Notes on every lead this user can see (archived leads too), deleted
    # notes included with deleted: true, oldest change first. Same fields as
    # the per-lead list.
    def feed
      scope = Note.with_deleted.where(notable_type: 'Lead')
      scope = scope.where(notable_id: lead_scope.with_deleted.select(:id)) unless admin_tier?
      rows, next_cursor, has_more = change_feed_page(scope.preload(:user, :assigned_user, audio_attachment: :blob),
                                                     table: 'notes')
      return if performed?

      render json: { notes: rows.map { |note| note_json(note) }, next_cursor: next_cursor, has_more: has_more }
    end

    # POST /api/leads/:lead_id/notes
    #   { "message": "..." }                        a text note (JSON or form)
    #   audio=<file> [message=...] [duration_seconds=12.5]   a voice note (multipart)
    # Saved under the caller, as created_by and assigned_to, like a note
    # added on the web lead page.
    def create
      unless can_add?
        return render json: { error: 'not_permitted', message: 'This account is not allowed to add notes.' },
                      status: :forbidden
      end

      message = params[:message].to_s.strip.presence
      upload = params[:audio]
      if upload.present? && !upload.is_a?(ActionDispatch::Http::UploadedFile)
        return invalid('audio', 'audio must be a file sent as multipart/form-data.')
      end
      if message.nil? && upload.blank?
        return invalid('message', 'Send a message, an audio file, or both.')
      end
      if message && message.length > MAX_MESSAGE_LENGTH
        return invalid('message', "message can be at most #{MAX_MESSAGE_LENGTH} characters.")
      end

      note = @lead.notes.build(message: message, created_by: @current_api_user.id,
                               assigned_to_id: @current_api_user.id)
      blob = nil
      if upload.present?
        blob = build_audio_blob(upload)
        return if performed?

        note.audio.attach(blob)
      end

      # So the note's history names the app user, as it would for a web note.
      PaperTrail.request.whodunnit = @current_api_user.id
      if note.save
        render json: { note: note_json(note.reload) }, status: :created
      else
        blob&.purge
        msgs = note.errors.full_messages
        render json: { error: 'invalid', message: msgs.to_sentence, errors: msgs }, status: :unprocessable_entity
      end
    end

    # GET /api/leads/:lead_id/notes/:id/audio[?download=1]
    def audio
      note = @lead.notes.preload(audio_attachment: :blob).find_by(id: params[:id])
      return render json: { message: 'Note not found.' }, status: :not_found unless note
      return render json: { message: 'This note has no recording.' }, status: :not_found unless note.voice?

      send_note_audio(note, download: ActiveModel::Type::Boolean.new.cast(params[:download]) == true)
    end

    # DELETE /api/leads/:lead_id/notes/:id
    # Archives the note (soft delete), as the web Delete does: it leaves the
    # lead page and the notes list, and can be restored on the CRM's Notes
    # page. A voice note keeps its recording until then. Repeating the call
    # succeeds, so a retry after a lost reply is not a 404.
    def destroy
      unless can_delete?
        return render json: { error: 'not_permitted', message: 'This account is not allowed to delete notes.' },
                      status: :forbidden
      end

      note = Note.with_deleted.where(notable: @lead).find_by(id: params[:id])
      return render json: { message: 'Note not found.' }, status: :not_found unless note

      PaperTrail.request.whodunnit = @current_api_user.id
      note.destroy! unless note.deleted?
      render json: { id: note.id, lead_id: @lead.id, deleted: true, message: 'Note deleted.' }
    end

    private

    def can_delete?
      return @can_delete if defined?(@can_delete)

      @can_delete = admin_tier? ||
                    @current_api_user.user_permissions.where(module: 'notes')
                                     .order(updated_at: :desc, id: :desc).first&.can_delete == true
    end

    def set_lead
      @lead = lead_scope.find_by(id: params[:lead_id])
      render json: { message: 'Lead not found.' }, status: :not_found unless @lead
    end

    def can_add?
      Ability.new(@current_api_user).can?(:add, :all)
    end

    def invalid(field, message, status: :unprocessable_entity, **extra)
      render json: { error: 'invalid', field: field, message: message, **extra }, status: status
    end

    # Uploads the recording; renders a 422 (and returns nil) when it isn't one.
    # Stored already marked analyzed: ActiveStorage's AnalyzeJob would look
    # the blob up in whichever tenant the Sidekiq worker is on, and the
    # server has no use for what it extracts.
    def build_audio_blob(upload)
      if upload.size.to_i <= 0
        return invalid('audio', 'The audio file is empty.')
      end
      if upload.size > Note::AUDIO_MAX_BYTES
        return invalid('audio', "The audio file is too large (at most #{Note::AUDIO_MAX_BYTES / 1.megabyte} MB).",
                       status: 413)
      end

      filename = upload.original_filename.presence || 'voice-note'
      content_type = Note.sniff_audio_type(upload.tempfile)
      unless content_type
        return invalid('audio', 'Not a recording we accept. Send M4A/AAC, MP3, OGG/Opus, WebM, 3GP/AMR or WAV.')
      end

      metadata = { analyzed: true, identified: true }
      if params[:duration_seconds].present?
        duration = Float(params[:duration_seconds].to_s, exception: false)
        unless duration&.positive? && duration < 24 * 3600
          return invalid('duration_seconds', 'duration_seconds must be a positive number of seconds.')
        end

        metadata[:duration] = duration.round(2)
      end

      upload.tempfile.rewind
      ActiveStorage::Blob.create_and_upload!(io: upload.tempfile, filename: filename,
                                             content_type: content_type, metadata: metadata, identify: false)
    end

    def parse_time(raw)
      Time.zone.iso8601(raw.to_s)
    rescue ArgumentError
      nil
    end

    # kind: "voice" when the note has a recording, else "text". A voice note
    # may have a message as well.
    def note_json(note)
      {
        id: note.id,
        lead_id: note.notable_id,
        kind: note.voice? ? 'voice' : 'text',
        message: note.message.presence,
        audio: note.voice? ? audio_json(note) : nil,
        created_by_id: note.created_by,
        created_by_name: note.user&.name,
        assigned_to_id: note.assigned_to_id,
        assigned_to_name: note.assigned_user&.name,
        created_at: note.created_at&.iso8601,
        updated_at: note.updated_at&.iso8601,
        deleted: note.deleted_at.present?
      }
    end

    def audio_json(note)
      blob = note.audio.blob
      {
        url: "#{request.base_url}/api/leads/#{note.notable_id}/notes/#{note.id}/audio",
        content_type: blob.content_type,
        byte_size: blob.byte_size,
        duration_seconds: note.audio_duration
      }
    end
  end
end
