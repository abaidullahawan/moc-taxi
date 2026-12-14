# Settings for the database backups, edited on Developer Tools > Backup
# Settings (pos_settings#backup_settings):
#   * when the nightly backup runs, and on/off,
#   * which companies it covers,
#   * the AWS S3 bucket and keys the dumps are uploaded to,
#   * how many days S3 keeps them, and whether the server keeps its own copy.
#
# Kept in Redis next to the email settings and for the same reasons (see
# EmailSchedule): global rather than per company, and no migration on every
# tenant database. The secret key is stored encrypted with a key derived from
# secret_key_base, so a Redis dump alone doesn't hand out the AWS account.
#
# Until a bucket and keys are saved, backups run exactly as before: dumped to
# shared/db_backup on this server and nowhere else.
module BackupSettings
  DEFAULT_TIME = '03:00'.freeze
  DEFAULT_RETENTION_DAYS = 30
  DEFAULT_PREFIX = 'db-backups'.freeze
  JOB_NAME = 'db_backups'.freeze

  # The regions S3 is most likely to be in for us; any other can be typed.
  REGIONS = %w[ap-south-1 me-central-1 me-south-1 eu-central-1 eu-west-1 us-east-1 us-west-2 ap-southeast-1].freeze

  module_function

  def key
    "moc:backup_settings:#{Rails.env}"
  end

  def settings
    stored = Sidekiq.redis { |r| r.hgetall(key) }
    retention = stored['retention_days'].presence&.to_i
    {
      enabled: stored['enabled'] != '0',
      time: EmailSchedule.valid_time?(stored['time']) ? stored['time'] : DEFAULT_TIME,
      companies: stored.key?('companies') ? stored['companies'].split(',') & tenants : legacy_companies,
      retention_days: retention && retention >= 0 ? retention : DEFAULT_RETENTION_DAYS,
      keep_local: stored['keep_local'] == '1',
      region: stored['region'].presence,
      bucket: stored['bucket'].presence,
      prefix: stored.key?('prefix') ? clean_prefix(stored['prefix']) : DEFAULT_PREFIX,
      access_key_id: stored['access_key_id'].presence,
      secret_access_key: decrypt(stored['secret_access_key'])
    }
  rescue StandardError => e
    # Redis down must not take the backups page or Sidekiq's boot with it.
    Rails.logger.error("[BackupSettings] #{e.class}: #{e.message}")
    { enabled: true, time: DEFAULT_TIME, companies: tenants, retention_days: DEFAULT_RETENTION_DAYS, keep_local: true,
      region: nil, bucket: nil, prefix: DEFAULT_PREFIX, access_key_id: nil, secret_access_key: nil }
  end

  # S3 is used only when all four are set.
  def aws_configured?(current = settings)
    current.values_at(:region, :bucket, :access_key_id, :secret_access_key).all?(&:present?)
  end

  # Saves only the keys given, so each form on the page posts its own part. A
  # blank secret keeps the stored one: the page never shows it back.
  def update!(**changes)
    if changes.key?(:time) && !EmailSchedule.valid_time?(changes[:time])
      raise ArgumentError, "Invalid time #{changes[:time].inspect}"
    end
    if changes.key?(:retention_days) && !(changes[:retention_days].is_a?(Integer) && changes[:retention_days] >= 0)
      raise ArgumentError, 'Days to keep must be 0 or more'
    end
    if changes[:bucket].present? && !changes[:bucket].match?(/\A[a-z0-9][a-z0-9.\-]{1,61}[a-z0-9]\z/)
      raise ArgumentError, "#{changes[:bucket].inspect} is not a valid S3 bucket name"
    end
    if changes[:region].present? && !changes[:region].match?(/\A[a-z]{2}(-[a-z]+)+-\d\z/)
      raise ArgumentError, "#{changes[:region].inspect} is not an AWS region (e.g. ap-south-1)"
    end

    fields = {}
    %i[enabled keep_local].each { |flag| fields[flag.to_s] = changes[flag] ? '1' : '0' if changes.key?(flag) }
    fields['time'] = changes[:time] if changes.key?(:time)
    fields['retention_days'] = changes[:retention_days].to_s if changes.key?(:retention_days)
    fields['companies'] = (Array(changes[:companies]) & tenants).join(',') if changes.key?(:companies)
    %i[region bucket access_key_id].each { |name| fields[name.to_s] = changes[name].to_s.strip if changes.key?(name) }
    fields['prefix'] = clean_prefix(changes[:prefix]) if changes.key?(:prefix)
    fields['secret_access_key'] = encrypt(changes[:secret_access_key].strip) if changes[:secret_access_key].present?

    Sidekiq.redis { |r| r.hset(key, fields) } if fields.any?
    apply!
  end

  # Forgets the AWS keys; backups go back to this server only.
  def clear_aws!
    Sidekiq.redis { |r| r.hdel(key, %w[access_key_id secret_access_key]) }
  end

  # The sidekiq-cron definition. EmailSchedule.apply! loads it together with
  # the email jobs: load_from_hash! deletes every job missing from the hash it
  # is given, so the two schedules must always be loaded as one.
  def cron_hash
    current = settings
    {
      JOB_NAME => {
        'cron' => EmailSchedule.cron_line(current[:time]),
        'class' => 'DbBackupJob',
        'queue' => 'default',
        'status' => current[:enabled] ? 'enabled' : 'disabled',
        'description' => 'Dump each chosen company database and upload it to S3 (Developer Tools > Backup Settings)'
      }
    }
  end

  def apply!
    EmailSchedule.apply!
  end

  def cron_job
    Sidekiq::Cron::Job.find(JOB_NAME)
  end

  def next_run
    Fugit::Cron.parse(EmailSchedule.cron_line(settings[:time]))&.next_time&.to_t&.in_time_zone(EmailSchedule::ZONE)
  end

  def tenants
    DailyDigestJob.tenants
  end

  # Before this page existed the nightly rake task backed up the companies
  # listed in the first user's extra_settings["db_backup_daily"]; that stays
  # the list until the page is saved.
  def legacy_companies
    list = Array(User.first&.extra_settings&.dig('db_backup_daily')) & tenants
    list.presence || tenants
  rescue StandardError
    tenants
  end

  # "  /Backups//moc/ " -> "Backups/moc"
  def clean_prefix(value)
    value.to_s.split('/').map { |part| part.strip.gsub(/[^A-Za-z0-9._\-]/, '-') }.reject(&:blank?).join('/')
  end

  def encryptor
    secret = Rails.application.key_generator.generate_key('moc backup settings', 32)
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
