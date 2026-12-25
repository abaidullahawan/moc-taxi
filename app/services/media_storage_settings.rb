# frozen_string_literal: true

# The Cloudflare R2 bucket saved WhatsApp media goes to (WhatsappMediaStore),
# entered on Developer Tools > Media Storage (pos_settings#media_storage).
#
# Kept in Redis like BackupSettings and for the same reasons: one value for
# the whole server rather than per company, read by Puma AND Sidekiq without
# a restart, and no migration. The secret key is stored encrypted with a key
# derived from secret_key_base, so a Redis dump alone doesn't hand it out.
#
# Saved values win over the R2_* environment variables when all of them are
# filled in; until then the environment is used, as before this page existed.
# Each process reads Redis at most every CACHE_FOR, so a change reaches every
# process within that time.
module MediaStorageSettings
  CACHE_FOR = 30 # seconds

  # R2 bucket names: 3-63 lowercase letters, digits and hyphens.
  BUCKET = /\A[a-z0-9][a-z0-9-]{1,61}[a-z0-9]\z/
  ACCOUNT = /\A[0-9a-f]{32}\z/
  ACCESS_KEY = /\A[A-Za-z0-9]{16,128}\z/
  # The S3 address Cloudflare shows for a bucket, with or without the bucket:
  # https://<account>.r2.cloudflarestorage.com, or .eu. / .fedramp. for a
  # bucket kept in that jurisdiction.
  R2_URL = %r{\Ahttps://([0-9a-f]{32})((?:\.(?:eu|fedramp))?)\.r2\.cloudflarestorage\.com(?:/([a-z0-9][a-z0-9-]{1,61}[a-z0-9]))?/?\z}i

  FIELDS = %w[account_id endpoint bucket access_key_id secret_access_key].freeze

  module_function

  def key
    "moc:media_storage:#{Rails.env}"
  end

  # { account_id:, endpoint:, bucket:, access_key_id:, secret_access_key:,
  #   tested_at:, test_ok:, test_message: } -- blanks are nil.
  def settings
    now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    return @settings if @settings && @read_at && now - @read_at < CACHE_FOR

    @read_at = now
    @settings = read
  end

  # Forgets this process's copy, after a change made here.
  def reload!
    @settings = nil
    @read_at = nil
  end

  def configured?(current = settings)
    current.values_at(:bucket, :access_key_id, :secret_access_key).all?(&:present?) &&
      (current[:account_id].present? || current[:endpoint].present?)
  end

  # Saves what is given. A blank secret keeps the stored one: the page never
  # shows it back. The account box takes the bucket's S3 address as well
  # (pasted from Cloudflare), and finds the account, the jurisdiction and,
  # when the bucket box is empty, the bucket in it.
  def update!(account_id:, bucket:, access_key_id:, secret_access_key:)
    account = account_id.to_s.strip
    bucket = bucket.to_s.strip.downcase
    endpoint = nil
    if (url = account.match(R2_URL))
      account = url[1].downcase
      endpoint = "https://#{account}#{url[2].downcase}.r2.cloudflarestorage.com" if url[2].present?
      bucket = url[3].downcase if bucket.blank? && url[3]
    end
    account = account.downcase
    access_key_id = access_key_id.to_s.strip
    secret = secret_access_key.to_s.strip

    raise ArgumentError, 'The account ID is 32 letters and digits (0-9, a-f), from the R2 overview page.' if account.present? && !account.match?(ACCOUNT)
    raise ArgumentError, "#{bucket.inspect} is not an R2 bucket name: 3 to 63 lowercase letters, digits and hyphens." if bucket.present? && !bucket.match?(BUCKET)
    raise ArgumentError, 'The access key ID is letters and digits only. Copy “Access Key ID”, not the token value.' if access_key_id.present? && !access_key_id.match?(ACCESS_KEY)
    raise ArgumentError, 'The secret access key has spaces in it. Copy it again from Cloudflare.' if secret.match?(/\s/)

    fields = { 'account_id' => account, 'endpoint' => endpoint.to_s, 'bucket' => bucket, 'access_key_id' => access_key_id }
    fields['secret_access_key'] = encrypt(secret) if secret.present?
    Sidekiq.redis do |r|
      r.hset(key, fields)
      # A new key or bucket: the last test no longer says anything about it.
      r.hdel(key, %w[tested_at test_ok test_message])
    end
    reload!
    settings
  end

  def clear!
    Sidekiq.redis { |r| r.del(key) }
    reload!
  end

  def record_test!(ok, message)
    Sidekiq.redis do |r|
      r.hset(key, { 'tested_at' => Time.current.to_i.to_s, 'test_ok' => ok ? '1' : '0', 'test_message' => message.to_s[0, 500] })
    end
    reload!
  end

  def read
    stored = Sidekiq.redis { |r| r.hgetall(key) }
    {
      account_id: stored['account_id'].presence,
      endpoint: stored['endpoint'].presence,
      bucket: stored['bucket'].presence,
      access_key_id: stored['access_key_id'].presence,
      secret_access_key: decrypt(stored['secret_access_key']),
      tested_at: stored['tested_at'].presence && Time.zone.at(stored['tested_at'].to_i),
      test_ok: stored['test_ok'] == '1',
      test_message: stored['test_message'].presence
    }
  rescue StandardError => e
    # Redis down must not stop media being served from the environment's R2.
    Rails.logger.error("[MediaStorageSettings] #{e.class}: #{e.message}")
    {}
  end

  def encryptor
    secret = Rails.application.key_generator.generate_key('moc media storage settings', 32)
    ActiveSupport::MessageEncryptor.new(secret)
  end

  def encrypt(value)
    encryptor.encrypt_and_sign(value)
  end

  def decrypt(value)
    value.present? ? encryptor.decrypt_and_verify(value) : nil
  rescue ActiveSupport::MessageEncryptor::InvalidMessage
    # secret_key_base changed since it was saved: ask for the key again.
    nil
  end
end
