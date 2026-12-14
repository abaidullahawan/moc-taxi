# Sends a voice note's recording, for the API (Api::LeadNotesApiController#audio)
# and the CRM's players (NoteAudiosController). Callers check access first.
#
# Byte ranges are honoured: iOS's player (and Safari's <audio>) refuses media
# from a server that does not answer a Range request with 206. Not
# ActiveStorage::Streaming: it pulls in ActionController::Live, which runs the
# action on another thread, and the tenant connection is not thread-safe
# (ApplicationRecord.set_connection). Recordings are capped at
# Note::AUDIO_MAX_BYTES, so reading one whole is fine.
module NoteAudioStreaming
  extend ActiveSupport::Concern

  private

  def send_note_audio(note, download: false)
    blob = note.audio.blob
    size = blob.byte_size
    disposition = download ? 'attachment' : 'inline'
    filename = note_audio_filename(note, blob)

    response.headers['Accept-Ranges'] = 'bytes'
    response.headers['Cache-Control'] = 'private, max-age=3600'

    range_header = request.headers['Range'].to_s
    return send_data(blob.download, type: blob.content_type, disposition: disposition, filename: filename) if range_header.blank?

    # One range only: players never ask for several, and a multipart reply
    # isn't worth the code. Several are answered with the first.
    range = Rack::Utils.get_byte_ranges(range_header, size)&.first
    unless range
      response.headers['Content-Range'] = "bytes */#{size}"
      return head(:range_not_satisfiable)
    end

    response.headers['Content-Range'] = "bytes #{range.begin}-#{range.end}/#{size}"
    send_data blob.download_chunk(range), type: blob.content_type, disposition: disposition,
                                          filename: filename, status: :partial_content
  end

  # "voice-note-<lead code>-<note id>.<ext>", whatever the phone called it.
  def note_audio_filename(note, blob)
    ext = blob.filename.extension_without_delimiter.presence
    lead = note.notable
    base = ['voice-note', lead.try(:code).to_s.gsub(/[^A-Za-z0-9_-]/, '').presence, note.id].compact.join('-')
    ext ? "#{base}.#{ext}" : base
  end
end
