# frozen_string_literal: true

# Lead routing: when the person a lead is assigned to has not responded
# within `timeout_minutes` of office time, LeadRoutingJob hands the lead to
# the next member of its pool. Edited on CRM Summary > Lead Response >
# Routing settings (CrmSummaryController#lead_routing).
#
# Kept under one key of the tenant's pos_settings.extra_settings (as
# CrmStageMap and Restaurant::Settings are): pos_settings is one row per
# tenant database, and a column would have to land on every tenant first.
#
#   "lead_routing": {
#     "enabled": true, "timeout_minutes": 15, "max_attempts": 3,
#     "office_days": [1, 2, 3, 4, 5, 6], "office_start": "09:00",
#     "office_end": "18:00", "only_new_stage": true, "fallback_pool_id": 4
#   }
#
# The clock only runs in office hours. A lead assigned at 17:55 with a
# 15-minute limit and a 18:00 close is due at 09:10 the next office day; one
# assigned at 23:00 is due at 09:15. Times are the app's zone (Karachi).
class LeadRoutingSettings
  KEY = 'lead_routing'

  TIMEOUTS = [5, 10, 15, 20, 30, 45, 60, 90, 120].freeze
  MAX_ATTEMPTS = (1..10).freeze
  DAY_NAMES = { 1 => 'Mon', 2 => 'Tue', 3 => 'Wed', 4 => 'Thu', 5 => 'Fri', 6 => 'Sat', 0 => 'Sun' }.freeze

  DEFAULTS = {
    'enabled' => false,
    'timeout_minutes' => 15,
    'max_attempts' => 3,
    'office_days' => [1, 2, 3, 4, 5, 6],
    'office_start' => '09:00',
    'office_end' => '18:00',
    'only_new_stage' => true,
    'fallback_pool_id' => nil
  }.freeze

  # The longest stretch searched for the next office minute. With no office
  # days at all (prevented by #update!) nothing would ever be due.
  SEARCH_DAYS = 14

  def self.current
    new(PosSetting.last)
  end

  attr_reader :pos_setting

  def initialize(pos_setting)
    @pos_setting = pos_setting
  end

  def raw
    value = pos_setting&.extra_settings.try(:[], KEY)
    DEFAULTS.merge(value.is_a?(Hash) ? value.transform_keys(&:to_s) : {})
  end

  def saved?
    pos_setting&.extra_settings.try(:[], KEY).is_a?(Hash)
  end

  def enabled?
    bool(raw['enabled'])
  end

  def timeout_minutes
    value = raw['timeout_minutes'].to_i
    value.positive? ? value : DEFAULTS['timeout_minutes']
  end

  # How many people a lead may be given to in one run of hand-offs, the first
  # assignee included. 3 = the first person plus two reassignments.
  def max_attempts
    raw['max_attempts'].to_i.clamp(MAX_ATTEMPTS.min, MAX_ATTEMPTS.max)
  end

  def office_days
    Array(raw['office_days']).map(&:to_i).select { |d| DAY_NAMES.key?(d) }.uniq
  end

  def office_start
    valid_time?(raw['office_start']) ? raw['office_start'] : DEFAULTS['office_start']
  end

  def office_end
    valid_time?(raw['office_end']) ? raw['office_end'] : DEFAULTS['office_end']
  end

  def only_new_stage?
    bool(raw['only_new_stage'])
  end

  def fallback_pool_id
    raw['fallback_pool_id'].presence&.to_i
  end

  def fallback_pool
    fallback_pool_id && Pool.active.find_by(id: fallback_pool_id)
  end

  # "Mon–Sat, 09:00–18:00"
  def office_label
    days = DAY_NAMES.keys.select { |d| office_days.include?(d) }
    names = days.map { |d| DAY_NAMES[d] }
    ordered = DAY_NAMES.keys
    run = days.size > 2 && days.each_cons(2).all? { |a, b| ordered.index(b) == ordered.index(a) + 1 }
    day_text = run ? "#{names.first}–#{names.last}" : names.join(', ')
    "#{day_text.presence || 'No days'}, #{office_start}–#{office_end}"
  end

  # --- office-hours clock -------------------------------------------------

  def open_at?(time)
    time = time.in_time_zone
    window = window_on(time.to_date)
    window.present? && time >= window.first && time < window.last
  end

  # `minutes` of office time after `from`.
  def add_office_minutes(from, minutes)
    time = from.in_time_zone
    remaining = minutes.to_i * 60

    (SEARCH_DAYS + 1).times do
      time = next_open_from(time)
      return nil if time.nil?

      window_end = window_on(time.to_date).last
      available = window_end - time
      return time + remaining if remaining <= available

      remaining -= available
      time = window_end
    end
    nil
  end

  # Office seconds between two times (for "responded in 4 min" figures that
  # don't count the night in between).
  def office_seconds_between(from, to)
    return 0 if from.nil? || to.nil? || to <= from

    total = 0
    day = from.in_time_zone.to_date
    while day <= to.in_time_zone.to_date
      window = window_on(day)
      if window
        start = [window.first, from].max
        stop = [window.last, to].min
        total += (stop - start) if stop > start
      end
      day += 1
    end
    total.to_i
  end

  # --- saving ---------------------------------------------------------------

  # Writes the settings back, leaving the other extra_settings keys alone.
  # Raises ArgumentError on a value the page should never send.
  def update!(params)
    start_at = params[:office_start].to_s
    end_at = params[:office_end].to_s
    raise ArgumentError, 'Office start and end must be times like 09:00.' unless valid_time?(start_at) && valid_time?(end_at)
    raise ArgumentError, 'Office hours must end after they start.' unless end_at > start_at

    days = Array(params[:office_days]).reject(&:blank?).map(&:to_i).select { |d| DAY_NAMES.key?(d) }.uniq.sort
    raise ArgumentError, 'Pick at least one office day.' if days.empty?

    timeout = params[:timeout_minutes].to_i
    raise ArgumentError, 'Pick a response time from the list.' unless TIMEOUTS.include?(timeout)

    pool_id = params[:fallback_pool_id].presence&.to_i
    raise ArgumentError, 'That pool no longer exists.' if pool_id && !Pool.exists?(id: pool_id)

    value = {
      'enabled' => bool(params[:enabled]),
      'timeout_minutes' => timeout,
      'max_attempts' => params[:max_attempts].to_i.clamp(MAX_ATTEMPTS.min, MAX_ATTEMPTS.max),
      'office_days' => days,
      'office_start' => start_at,
      'office_end' => end_at,
      'only_new_stage' => bool(params[:only_new_stage]),
      'fallback_pool_id' => pool_id
    }
    extra = (pos_setting.extra_settings.is_a?(Hash) ? pos_setting.extra_settings : {}).merge(KEY => value)
    pos_setting.update!(extra_settings: extra)
    value
  end

  private

  # [open, close] on `date`, or nil when the office is shut that day.
  def window_on(date)
    return nil unless office_days.include?(date.wday)

    [at(date, office_start), at(date, office_end)]
  end

  def at(date, hhmm)
    hour, minute = hhmm.split(':').map(&:to_i)
    Time.zone.local(date.year, date.month, date.day, hour, minute)
  end

  # `time` itself when the office is open then, else the next opening.
  def next_open_from(time)
    date = time.to_date
    (SEARCH_DAYS + 1).times do
      window = window_on(date)
      if window
        return time if time >= window.first && time < window.last
        return window.first if time < window.first
      end
      date += 1
      time = Time.zone.local(date.year, date.month, date.day)
    end
    nil
  end

  def valid_time?(value)
    value.to_s.match?(/\A([01]\d|2[0-3]):[0-5]\d\z/)
  end

  def bool(value)
    ActiveModel::Type::Boolean.new.cast(value) == true
  end
end
