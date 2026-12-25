# frozen_string_literal: true

require 'open3'

# Voice messages recorded in the chat dock's browser (MediaRecorder), made
# into what WhatsApp plays as a voice note: Ogg Opus, mono.
#
# Browsers record different things: Chrome and Edge WebM/Opus, Firefox
# Ogg/Opus, Safari MP4/AAC. .prepare converts any of them with ffmpeg, which
# also proves the upload is audio (video and anything else is dropped or
# refused) and cuts it at MAX_SECONDS.
#
#   EvolutionApi#send_voice     sends the result with Evolution's own
#                               conversion on (it re-encodes for WhatsApp);
#                               without ffmpeg here it sends the recording as is
#   WhatsappCloudApi#send_voice Meta accepts only Ogg Opus for voice, so an
#                               official number needs ffmpeg (.available?)
module WhatsappVoice
  MAX_SECONDS = 300
  MAX_BYTES = 10.megabytes
  CONVERT_TIMEOUT = 60 # seconds ffmpeg may take
  # What a browser recording reads as (Marcel, from its bytes): WebM and MP4
  # recordings are often reported as video/*.
  RECORDING_TYPES = %w[
    audio/webm video/webm audio/ogg application/ogg audio/opus audio/mp4 video/mp4 audio/x-m4a audio/m4a
    audio/aac audio/mpeg audio/wav audio/x-wav audio/vnd.wave
  ].freeze
  OGG = 'audio/ogg'

  class ConversionError < EvolutionApi::Error; end

  module_function

  def recording?(mime)
    RECORDING_TYPES.include?(mime.to_s)
  end

  # ffmpeg (with an Opus encoder) on this server. Checked once per process.
  def available?
    return @available unless @available.nil?

    out, status = Open3.capture2e('ffmpeg', '-hide_banner', '-encoders')
    @available = status.success? && out.include?('libopus')
  rescue SystemCallError
    @available = false
  end

  # [bytes, mimetype] to send: Ogg Opus when ffmpeg is here, else the
  # recording untouched (and its own type). Raises ConversionError when ffmpeg
  # cannot read it as audio.
  def prepare(data, mime)
    return [data, mime] unless available?

    [to_ogg(data), OGG]
  end

  # Mono Opus at 32 kbit/s in Ogg, the shape of a phone's own voice note.
  # Through temp files, not pipes: an MP4 keeps its index at the end.
  def to_ogg(data)
    Dir.mktmpdir('wa-voice') do |dir|
      input = File.join(dir, 'in')
      output = File.join(dir, 'out.ogg')
      File.binwrite(input, data)
      _out, err, status = Open3.capture3(
        'timeout', CONVERT_TIMEOUT.to_s, 'ffmpeg', '-hide_banner', '-loglevel', 'error', '-y', '-i', input,
        '-vn', '-map', '0:a:0', '-ac', '1', '-ar', '48000', '-c:a', 'libopus', '-b:a', '32k', '-application', 'voip',
        '-t', MAX_SECONDS.to_s, '-f', 'ogg', output
      )
      ogg = File.exist?(output) ? File.binread(output) : ''
      unless status.success? && ogg.bytesize.positive?
        Rails.logger.warn("[WhatsappVoice] ffmpeg failed (#{status.exitstatus}): #{err.to_s.lines.last(2).join.strip}")
        raise ConversionError, 'That recording could not be read as audio. Record it again.'
      end
      ogg
    end
  end
end
