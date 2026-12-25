# frozen_string_literal: true

# Where saved WhatsApp media (WhatsappMediaFile) lives: a Cloudflare R2
# bucket, or a folder on this server where R2 is not set up (development and
# tests). Objects are named by the sha256 of what was saved, so one file sent
# to many chats is stored once.
#
# R2, over its S3-compatible API (aws-sdk-s3): the bucket and key saved on
# Developer Tools > Media Storage (MediaStorageSettings), else these from the
# environment of Puma AND Sidekiq:
#   R2_ACCOUNT_ID          Cloudflare account id (or R2_ENDPOINT, any
#                          S3-compatible endpoint URL)
#   R2_ACCESS_KEY_ID       an R2 API token's access key, Object Read & Write
#   R2_SECRET_ACCESS_KEY   on this bucket only
#   R2_BUCKET              the bucket, kept private (no public access)
#
# WHATSAPP_MEDIA_STORE=r2|disk|off overrides the choice. Without it: R2 when
# its four values are set, else the disk in development (storage/whatsapp/
# media), else off -- production never fills its own disk by accident, and
# tests save nothing unless they turn it on (WHATSAPP_MEDIA_STORE=disk, in
# their own folder).
module WhatsappMediaStore
  class Error < StandardError; end

  R2_KEYS = %w[R2_ACCESS_KEY_ID R2_SECRET_ACCESS_KEY R2_BUCKET].freeze

  module_function

  # :r2, :disk or nil (off).
  def backend
    case ENV['WHATSAPP_MEDIA_STORE'].to_s.strip.downcase
    when 'r2' then (:r2 if r2_configured?)
    when 'disk' then :disk
    when 'off' then nil
    else
      if r2_configured? then :r2
      elsif Rails.env.development? then :disk
      end
    end
  end

  def enabled?
    !backend.nil?
  end

  def r2_configured?
    r2.present?
  end

  # { endpoint:, bucket:, access_key_id:, secret_access_key:, source: } -- the
  # page's when it is complete (source :page), else the environment's (:env),
  # else nil.
  def r2
    saved = MediaStorageSettings.settings
    if MediaStorageSettings.configured?(saved)
      return { endpoint: saved[:endpoint].presence || "https://#{saved[:account_id]}.r2.cloudflarestorage.com",
               bucket: saved[:bucket], access_key_id: saved[:access_key_id],
               secret_access_key: saved[:secret_access_key], source: :page }
    end
    return unless R2_KEYS.all? { |k| ENV[k].present? } && (ENV['R2_ACCOUNT_ID'].present? || ENV['R2_ENDPOINT'].present?)

    { endpoint: ENV['R2_ENDPOINT'].presence || "https://#{ENV['R2_ACCOUNT_ID']}.r2.cloudflarestorage.com",
      bucket: ENV['R2_BUCKET'], access_key_id: ENV['R2_ACCESS_KEY_ID'],
      secret_access_key: ENV['R2_SECRET_ACCESS_KEY'], source: :env }
  end

  # Writes, reads back and deletes a small file in the bucket, now. Raises
  # Error with a plain sentence when any step fails.
  def test!
    config = r2 or raise Error, 'R2 is not set up: fill in the account ID, bucket and both keys.'
    key = "whatsapp/_connection-test/#{Time.now.utc.strftime('%Y%m%d%H%M%S')}-#{SecureRandom.hex(4)}.txt"
    body = "MunshiOnClick connection test #{SecureRandom.hex(8)}"
    step = 'write'
    s3.put_object(bucket: config[:bucket], key: key, body: body, content_type: 'text/plain')
    step = 'read back'
    got = s3.get_object(bucket: config[:bucket], key: key).body.read
    raise Error, 'The file read back was not the one written.' unless got == body

    step = 'delete'
    s3.delete_object(bucket: config[:bucket], key: key)
    true
  rescue Error
    raise
  rescue StandardError => e
    raise Error, test_failure(e, step, config)
  end

  # What went wrong, in words a developer can act on.
  def test_failure(error, step, config)
    name = error.class.name.to_s.demodulize
    bucket = config && config[:bucket]
    case name
    when 'InvalidAccessKeyId', 'SignatureDoesNotMatch', 'Unauthorized'
      'Cloudflare did not accept the key: the access key ID or the secret is wrong. Copy both again, or make a new API token.'
    when 'AccessDenied', 'Forbidden'
      if step == 'write'
        "The key can’t write to “#{bucket}”. Give the API token “Object Read & Write” on this bucket (not Read only)."
      else
        "The key can’t #{step} in “#{bucket}”. Give the API token “Object Read & Write” on this bucket."
      end
    when 'NoSuchBucket'
      "This account has no bucket named “#{bucket}”. Check the bucket name and the account ID."
    when 'NetworkingError', 'SocketError', 'ConnectionFailed'
      "This server could not reach Cloudflare (#{error.message.to_s[0, 120]}). Check the account ID."
    else
      "Could not #{step} the test file: #{name}: #{error.message.to_s[0, 200]}"
    end
  end

  # For Settings → WhatsApp.
  def label
    case backend
    when :r2 then 'Cloudflare R2'
    when :disk then 'this server’s disk'
    end
  end

  def key_for(sha)
    "whatsapp/#{sha[0, 2]}/#{sha}"
  end

  def write(key, data, content_type)
    case backend
    when :r2
      s3.put_object(bucket: bucket, key: key, body: data, content_type: content_type.presence || 'application/octet-stream')
    when :disk
      path = disk_path(key)
      FileUtils.mkdir_p(File.dirname(path))
      tmp = "#{path}.#{SecureRandom.hex(4)}.new"
      File.binwrite(tmp, data)
      File.rename(tmp, path)
    else raise Error, 'Saving WhatsApp media is not set up.'
    end
    true
  rescue Error
    raise
  rescue StandardError => e
    raise Error, "#{e.class}: #{e.message}"
  end

  # The bytes, or nil when the object is not there.
  def read(key)
    case backend
    when :r2 then s3.get_object(bucket: bucket, key: key).body.read
    when :disk
      path = disk_path(key)
      File.binread(path) if File.file?(path)
    end
  rescue StandardError => e
    return nil if defined?(Aws::S3::Errors::NoSuchKey) && e.is_a?(Aws::S3::Errors::NoSuchKey)

    raise Error, "#{e.class}: #{e.message}"
  end

  def exist?(key)
    case backend
    when :r2
      s3.head_object(bucket: bucket, key: key)
      true
    when :disk then File.file?(disk_path(key))
    else false
    end
  rescue StandardError => e
    return false if defined?(Aws::S3::Errors::NotFound) && e.is_a?(Aws::S3::Errors::NotFound)

    raise Error, "#{e.class}: #{e.message}"
  end

  def delete(key)
    case backend
    when :r2 then s3.delete_object(bucket: bucket, key: key)
    when :disk then FileUtils.rm_f(disk_path(key))
    end
    true
  rescue StandardError => e
    raise Error, "#{e.class}: #{e.message}"
  end

  # A link the browser can fetch the object from directly, for a big video
  # (R2 only; nil on the disk). Signed, private and short-lived, and it
  # names the type and file name the app keeps for that message.
  def url(key, content_type:, file_name:, inline:, expires_in: 15.minutes)
    return unless backend == :r2

    disposition = "#{inline ? 'inline' : 'attachment'}; filename=\"#{file_name.to_s.gsub(/[^\w.\- ]/, '_')}\""
    Aws::S3::Presigner.new(client: s3).presigned_url(
      :get_object, bucket: bucket, key: key, expires_in: expires_in.to_i,
                   response_content_type: content_type, response_content_disposition: disposition
    )
  end

  def bucket
    r2&.fetch(:bucket)
  end

  def endpoint
    r2&.fetch(:endpoint)
  end

  # One client per process and set of credentials; a key saved on the page
  # makes a new one.
  def s3
    require 'aws-sdk-s3'
    config = r2 or raise Error, 'R2 is not set up.'
    signature = Digest::SHA256.hexdigest(config.values_at(:endpoint, :access_key_id, :secret_access_key).join("\n"))
    @s3 = nil unless @s3_signature == signature
    @s3_signature = signature
    @s3 ||= Aws::S3::Client.new(
      endpoint: config[:endpoint], region: ENV.fetch('R2_REGION', 'auto'),
      access_key_id: config[:access_key_id], secret_access_key: config[:secret_access_key],
      force_path_style: true, http_open_timeout: 10, http_read_timeout: 120, retry_limit: 2
    )
  end

  def root
    @root ||= if ENV['WHATSAPP_MEDIA_DIR'].present? then Pathname(ENV['WHATSAPP_MEDIA_DIR'])
              elsif Rails.env.test? then Rails.root.join('tmp/whatsapp_media_test')
              else Rails.root.join('storage/whatsapp/media')
              end
  end

  # Tests point it at their own folder.
  def root=(path)
    @root = path && Pathname(path)
  end

  def disk_path(key)
    raise Error, 'bad key' unless key.match?(%r{\Awhatsapp/[0-9a-f]{2}/[0-9a-f]{64}\z})

    root.join(key).to_s
  end
end
