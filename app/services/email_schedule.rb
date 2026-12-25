# Settings for the automatic emails, edited on Developer Tools > Email
# Settings (pos_settings#email_settings):
#   * the daily report's time and on/off,
#   * whether the user performance email goes out with it,
#   * whether new-lead alerts go out,
#   * activity alerts: how often (off / every 5 minutes to 12 hours), which
#     kinds of records they cover, and whether today's and yesterday's
#     follow-ups (with a PDF) ride along.
#
# Kept in Redis next to the sidekiq-cron jobs it drives, not in a table: the
# setting is global rather than per company, and a migration would have to run
# on every tenant database. The Sidekiq initializer rebuilds the cron jobs from
# here on every boot, so a restart never resets them to the defaults.
module EmailSchedule
  DEFAULT_TIME = '09:00'.freeze
  ZONE = 'Asia/Karachi'.freeze
  JOB_NAME = 'daily_digest'.freeze
  ACTIVITY_JOB_NAME = 'activity_alerts'.freeze
  PERFORMANCE_JOB_NAME = 'user_performance'.freeze

  # Minutes between activity emails. Each company gets at most one email per
  # interval, and only when something changed -- Gmail caps a normal account
  # at about 500 emails a day, which a per-record email would blow through.
  # 720 runs at 12 AM and 12 PM Pakistan time.
  ACTIVITY_INTERVALS = [0, 5, 15, 30, 60, 720].freeze
  DEFAULT_ACTIVITY_INTERVAL = 720

  # The records activity alerts can cover, by PaperTrail item_type. The rest
  # of what PaperTrail tracks (invoice lines, stock rows, ledger lines...) is
  # written automatically alongside these and only joins with "everything".
  ACTIVITY_TYPES = {
    'PurchaseSaleDetail' => 'Sales & purchases (with returns)',
    'Sale' => 'Sales',
    'Purchase' => 'Purchases',
    'ExpenseEntry' => 'Expenses',
    'Payment' => 'Payments',
    'Order' => 'Orders',
    'Product' => 'Products',
    'SysUser' => 'Customers & suppliers',
    'Account' => 'Accounts',
    'Staff' => 'Staff',
    'Salary' => 'Salaries',
    'Loan' => 'Loans',
    'Investment' => 'Investments',
    'Contract' => 'Contracts',
    'Lead' => 'Leads'
  }.freeze

  # The PaperTrail item types a setting covers, where one kind of record spans
  # tables since the voucher and order splits. Keyed by the setting's stored
  # value, so saved settings keep meaning the same records: "Sales &
  # purchases" was every invoice, which now lives in the four split tables.
  ACTIVITY_ITEM_TYPES = {
    'PurchaseSaleDetail' => %w[PurchaseSaleDetail Sale Purchase SaleReturn PurchaseReturn],
    'Order' => %w[Order SaleOrder PurchaseOrder]
  }.freeze

  module_function

  def item_types_for(types)
    Array(types).flat_map { |type| ACTIVITY_ITEM_TYPES.fetch(type, [type]) }.uniq
  end

  def key
    "moc:email_settings:#{Rails.env}"
  end

  def settings
    stored = Sidekiq.redis { |r| r.hgetall(key) }
    interval = stored['activity_interval'].presence&.to_i
    types = stored['activity_types']&.split(',')&.select { |type| ACTIVITY_TYPES.key?(type) }
    {
      time: valid_time?(stored['time']) ? stored['time'] : DEFAULT_TIME,
      enabled: stored['enabled'] != '0',
      lead_alerts: stored['lead_alerts'] != '0',
      performance: stored['performance'] != '0',
      activity_interval: ACTIVITY_INTERVALS.include?(interval) ? interval : DEFAULT_ACTIVITY_INTERVAL,
      activity_types: types || ACTIVITY_TYPES.keys,
      activity_everything: stored['activity_everything'] == '1',
      activity_follow_ups: stored['activity_follow_ups'] != '0'
    }
  rescue StandardError => e
    # Redis down must not take the page, a lead save or Sidekiq's boot with it.
    Rails.logger.error("[EmailSchedule] #{e.class}: #{e.message}")
    { time: DEFAULT_TIME, enabled: true, lead_alerts: true, performance: true, activity_interval: DEFAULT_ACTIVITY_INTERVAL,
      activity_types: ACTIVITY_TYPES.keys, activity_everything: false, activity_follow_ups: true }
  end

  # Saves only the keys given, so each form on the page can post its own part.
  def update!(**changes)
    if changes.key?(:time) && !valid_time?(changes[:time])
      raise ArgumentError, "Invalid time #{changes[:time].inspect}"
    end
    if changes.key?(:activity_interval) && !ACTIVITY_INTERVALS.include?(changes[:activity_interval])
      raise ArgumentError, "Invalid interval #{changes[:activity_interval].inspect}"
    end

    fields = {}
    fields['time'] = changes[:time] if changes.key?(:time)
    %i[enabled lead_alerts performance activity_everything activity_follow_ups].each do |flag|
      fields[flag.to_s] = changes[flag] ? '1' : '0' if changes.key?(flag)
    end
    fields['activity_interval'] = changes[:activity_interval].to_s if changes.key?(:activity_interval)
    if changes.key?(:activity_types)
      fields['activity_types'] = Array(changes[:activity_types]).select { |type| ACTIVITY_TYPES.key?(type) }.join(',')
    end

    Sidekiq.redis { |r| r.hset(key, fields) } if fields.any?
    apply!
  end

  def lead_alerts_enabled?
    settings[:lead_alerts]
  end

  # "09:30" -> "30 9 * * * Asia/Karachi"
  def cron_line(time = settings[:time])
    hour, minute = time.split(':').map(&:to_i)
    "#{minute} #{hour} * * * #{ZONE}"
  end

  # 15 -> "*/15 * * * *", 60 -> "0 * * * *", 720 -> "0 */12 * * *"
  def activity_cron_line(interval)
    if interval == 60 then "0 * * * * #{ZONE}"
    elsif (interval % 60).zero? then "0 */#{interval / 60} * * * #{ZONE}"
    else "*/#{interval} * * * * #{ZONE}"
    end
  end

  # 0 -> "Off", 15 -> "Every 15 minutes", 720 -> "Every 12 hours"
  def interval_label(minutes)
    return 'Off' if minutes.zero?
    return "Every #{minutes} minutes" if minutes < 60

    hours = minutes / 60
    hours == 1 ? 'Every hour' : "Every #{hours} hours"
  end

  # The sidekiq-cron definitions, used by the initializer on boot and by
  # apply! when the page saves.
  def cron_hash
    current = settings
    interval = current[:activity_interval]
    {
      JOB_NAME => {
        'cron' => cron_line(current[:time]),
        'class' => 'DailyDigestJob',
        'queue' => 'default',
        'status' => current[:enabled] ? 'enabled' : 'disabled',
        'description' => "Daily report email + PDF to each company's Email To/CC/BCC, for the previous day"
      },
      # At the daily report's time. ActiveJobTenantLock runs the two one
      # after the other, so they never switch tenant under each other.
      PERFORMANCE_JOB_NAME => {
        'cron' => cron_line(current[:time]),
        'class' => 'UserPerformanceJob',
        'queue' => 'default',
        'status' => current[:performance] ? 'enabled' : 'disabled',
        'description' => "Each CRM user's work the previous day, to each company's Email To/CC/BCC"
      },
      ACTIVITY_JOB_NAME => {
        'cron' => activity_cron_line(interval.positive? ? interval : DEFAULT_ACTIVITY_INTERVAL),
        'class' => 'ActivityAlertJob',
        'queue' => 'default',
        'status' => interval.positive? ? 'enabled' : 'disabled',
        'description' => 'Email each company what was created, edited or deleted since the last activity email'
      }
    }
  end

  # Rewrites the cron jobs in Redis. sidekiq-cron's poller reads them from
  # there, so a change takes effect within a minute, without restarting Sidekiq.
  # The backup job rides along: load_from_hash! deletes any job not in the
  # hash, so loading either schedule alone would wipe the other.
  #
  # Lead routing's every-minute job, the daily WhatsApp token renewal and the
  # WhatsApp numbers' health check, the nightly WhatsApp media prune and the
  # every-minute scheduled WhatsApp messages ride along for the same reason.
  def apply!
    Sidekiq::Cron::Job.load_from_hash!(cron_hash.merge(BackupSettings.cron_hash).merge(LeadRoutingJob.cron_hash)
                                                 .merge(WhatsappTokenRefreshJob.cron_hash)
                                                 .merge(WhatsappHealthJob.cron_hash)
                                                 .merge(WhatsappMediaPruneJob.cron_hash)
                                                 .merge(WhatsappScheduledMessagesJob.cron_hash))
  end

  def cron_job
    Sidekiq::Cron::Job.find(JOB_NAME)
  end

  def activity_cron_job
    Sidekiq::Cron::Job.find(ACTIVITY_JOB_NAME)
  end

  def performance_cron_job
    Sidekiq::Cron::Job.find(PERFORMANCE_JOB_NAME)
  end

  def next_run
    Fugit::Cron.parse(cron_line)&.next_time&.to_t&.in_time_zone(ZONE)
  end

  def valid_time?(time)
    time.to_s.match?(/\A([01]\d|2[0-3]):[0-5]\d\z/)
  end
end
