# frozen_string_literal: true

require 'open3'

# Makes a photo smaller before it is saved (WhatsappMediaFile.keep!): turned
# upright, metadata stripped, at most 1600 px on its longer side (what
# WhatsApp itself sends), re-encoded as JPEG at quality 80. Kept only when
# that saves at least a tenth; otherwise the original is saved as it came.
#
# PNGs only when they have no transparency (a screenshot, not a logo).
# WebP, GIF and everything else are left alone. Needs ImageMagick's
# `convert` on the server; without it, photos are saved as they came.
module WhatsappMediaShrink
  MAX_SIDE = 1600
  QUALITY = 80
  TIMEOUT = 30 # seconds per photo
  MIN_SAVING = 0.9

  module_function

  # [bytes, mime]: smaller when it could be made smaller, else data and mime.
  def image(data, mime)
    return [data, mime] unless available? && %w[image/jpeg image/png].include?(mime)
    return [data, mime] if mime == 'image/png' && !opaque?(data)

    out, status = Open3.capture2(
      'timeout', TIMEOUT.to_s, 'convert', '-limit', 'memory', '256MiB', "#{mime.split('/').last}:-",
      '-auto-orient', '-strip', '-resize', "#{MAX_SIDE}x#{MAX_SIDE}>", '-sampling-factor', '4:2:0',
      '-quality', QUALITY.to_s, '-interlace', 'JPEG', 'jpg:-',
      stdin_data: data, binmode: true
    )
    return [data, mime] unless status.success? && out.bytesize.positive? && out.bytesize <= data.bytesize * MIN_SAVING

    [out, 'image/jpeg']
  rescue StandardError => e
    Rails.logger.warn("[WhatsappMediaShrink] #{e.class}: #{e.message}")
    [data, mime]
  end

  def opaque?(data)
    out, status = Open3.capture2('timeout', '10', 'identify', '-format', '%[opaque]', 'png:-',
                                 stdin_data: data, binmode: true)
    status.success? && out.strip.casecmp?('true')
  end

  def available?
    return @available unless @available.nil?

    @available = system('which convert identify > /dev/null 2>&1') ? true : false
  end
end
