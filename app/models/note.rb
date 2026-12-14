class Note < ApplicationRecord
  # Soft delete + versioning, so the Notes listing gets the same
  # Records/Archived tab pair and restore path as every other CRM index
  # (v2/zerobase/shared/_crm_settings_index.html.erb requires them).
  acts_as_paranoid
  has_paper_trail ignore: [:updated_at]

  belongs_to :assigned_user, class_name: :User, optional: true, foreign_key: :assigned_to_id
  belongs_to :user, optional: true, foreign_key: :created_by
  belongs_to :notable, polymorphic: true

  # Voice note: a short recording, sent through the Leads API
  # (POST /api/leads/:id/notes with an `audio` file). A note may carry a
  # message, a recording, or both. Served only through NoteAudio (the web's
  # /note_audios/:id and the API's .../notes/:id/audio), never through
  # ActiveStorage's own routes: those skip the tenant switch, so a signed blob
  # id would be looked up in whichever company's database the process last
  # used.
  has_one_attached :audio

  AUDIO_MAX_BYTES = 10.megabytes
  # What phones record: AAC/M4A (iOS, Android), 3GP/AMR (older Android),
  # Opus in Ogg/WebM (browsers, WhatsApp-style recorders), MP3 and WAV.
  # An audio-only MP4/WebM/3GP is often identified as video/*, so those are
  # accepted too; every one of them plays in an <audio> element.
  AUDIO_TYPES = %w[
    audio/mpeg audio/mp3 audio/mp4 audio/x-m4a audio/m4a audio/aac audio/x-aac
    audio/ogg audio/opus audio/webm audio/wav audio/x-wav audio/wave audio/vnd.wave
    audio/3gpp audio/3gpp2 audio/amr audio/flac audio/x-flac
    video/mp4 video/webm video/3gpp video/ogg
  ].freeze

  # MP4-family containers (M4A, 3GP, MP4): told apart by the `ftyp` brand,
  # as Marcel files 3GP under video/quicktime.
  ISO_MEDIA_TYPES = %w[audio/mp4 video/mp4 video/quicktime video/3gpp video/3gpp2 audio/3gpp audio/3gpp2].freeze

  # The recording's type, from its bytes alone, or nil when it isn't audio
  # we accept. Never from the file name or the declared type: given those,
  # Marcel falls back to them when the bytes match nothing, so a text file
  # named note.m4a would pass as audio/x-m4a.
  def self.sniff_audio_type(io)
    io.rewind
    head = io.read(64).to_s.b
    io.rewind
    type = Marcel::MimeType.for(io)
    io.rewind

    if ISO_MEDIA_TYPES.include?(type)
      brand = head[8, 4].to_s
      return brand.start_with?('3g2') ? 'audio/3gpp2' : (brand.start_with?('3g') ? 'audio/3gpp' : 'audio/mp4')
    end
    # Raw AAC in ADTS frames (some Android/React Native recorders): sync word
    # 0xFFF with layer bits 00 -- MP3 frames, which share the sync word, have
    # a non-zero layer and are caught by Marcel above.
    # An Ogg stream whose codec Marcel doesn't name; recorders only put audio in Ogg.
    return 'audio/ogg' if type == 'application/ogg'
    return 'audio/aac' if type == 'application/octet-stream' && head.bytesize >= 2 &&
                          head.getbyte(0) == 0xFF && (head.getbyte(1) & 0xF6) == 0xF0

    AUDIO_TYPES.include?(type) ? type : nil
  end

  def voice?
    audio.attached?
  end

  # Seconds, as the recording app reported it (no ffprobe on the server).
  def audio_duration
    duration = audio.attached? ? audio.blob.metadata['duration'] : nil
    duration.present? ? duration.to_f : nil
  end

  # Notes are polymorphic but only ever attached to leads today (all 329 rows).
  # The CRM listing is a LEAD notes listing, so it scopes explicitly rather than
  # assuming notable_type -- a note on any future notable type must not silently
  # appear under CRM > Notes.
  scope :for_leads, -> { where(notable_type: 'Lead') }

  # `notable` is polymorphic, so Ransack cannot join it and `notable_of_Lead_type_...`
  # is awkward in a search form. This ransacker exposes the lead's name as a plain
  # sortable/searchable key on the notes listing.
  ransacker :lead_name do
    Arel.sql('(SELECT leads.name FROM leads WHERE leads.id = notes.notable_id)')
  end
end
