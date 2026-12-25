# frozen_string_literal: true

# Whether each QR-linked number (WhatsappNumber, Evolution) is still
# receiving messages.
#
# A linked device can die on WhatsApp's side while the gateway still reports
# it "open": WhatsApp keeps accepting the connection but stops delivering to
# it -- first the replies typed on the phone, then everything. Nothing on the
# connection says so (the 2026-12 "afifa uppal" number showed Linked for days
# with nothing arriving). The one sign is the messages themselves, so this
# reads the newest message received in the app's own copy (WhatsappMessage).
#
#   WhatsappHealth.for(numbers, states)
#   # => { number_id => Status(last_in: Time or nil, quiet: true/false,
#   #                          restarted_at: Time or nil) }
#
# quiet: linked ("open"), has received before, and nothing for QUIET_AFTER.
# A number nobody writes to can be quiet too, so the page asks rather than
# tells. WhatsappHealthJob restarts a quiet number's connection on its own,
# at most once per RESTART_EVERY; a restart that changes nothing leaves the
# phone to re-link (Settings → WhatsApp says how).
#
# Only one-to-one chats count: groups are not kept in WhatsappMessage.
#
# lagging: the other way a link fails, and the more common one. It goes on
# receiving, but only what WhatsApp held back, hours or days late: each
# reconnect (every ~50 minutes) hands over one held-back batch, then it
# stalls again. Such a number is never quiet for QUIET_AFTER -- each batch
# looks like traffic -- so "afifa uppal" (2026-12-12 to 12-16) and Rawahel
# (12-14 to 12-16) were ~a day behind for days with no warning. The webhook
# notes how late every message arrives (.note_arrivals): at least LAG_MIN
# late arrivals within LAG_WINDOW, and none on time, is lagging.
# WhatsappHealthJob restarts a lagging number every LAG_RESTART_EVERY (each
# restart releases the next held-back batch) until messages arrive on time;
# on 2026-12-16 that brought both numbers back without the phone.
class WhatsappHealth
  QUIET_AFTER = 24.hours
  WINDOW = 14.days
  RESTART_EVERY = 12.hours
  # An arrival is on time within ON_TIME of being sent, late after LATE.
  # Older than LATE_MAX_AGE is old history (a chat being read back), not lag.
  ON_TIME = 10.minutes
  LATE = 30.minutes
  LATE_MAX_AGE = 7.days
  LAG_WINDOW = 1.hour
  LAG_MIN = 3
  # Less than the job's 30 minutes, so each run may restart again.
  LAG_RESTART_EVERY = 25.minutes

  Status = Struct.new(:last_in, :quiet, :restarted_at, :lagging, :on_time_at, :late_count, keyword_init: true) do
    def quiet? = quiet
    def lagging? = lagging
  end

  # numbers: WhatsappNumbers of one company or several. states: the
  # gateway's { instance => { state: } } (EvolutionApi.instances).
  def self.for(numbers, states, now: Time.current)
    numbers = Array(numbers).reject(&:cloud?)
    return {} if numbers.empty?

    last = last_received(numbers, now: now)
    numbers.to_h do |number|
      linked = states.dig(number.instance, :state) == 'open'
      last_in = last[number.id]
      seen = arrivals(number.instance, now: now)
      # Day-old messages still arriving: lagging, though its newest message is
      # old enough to look quiet.
      lagging = linked && seen[:late].size >= LAG_MIN &&
                (seen[:on_time_at].nil? || seen[:on_time_at] < now - LAG_WINDOW)
      quiet = linked && !lagging && (last_in.nil? || last_in < now - QUIET_AFTER) && received_before?(number, last_in)
      [number.id, Status.new(last_in: last_in, quiet: quiet, restarted_at: restarted_at(number), lagging: lagging,
                             on_time_at: seen[:on_time_at], late_count: seen[:late].size)]
    end
  end

  # From the webhook (WhatsappEventsEndpoint), for each messages.upsert:
  # notes when a message last arrived on time and when late ones arrived.
  # Only messages from others: ours sent from the app always arrive on time,
  # even over a stalled link. Status broadcasts and messages without a time
  # (some held-back ones say 1970) are left out.
  def self.note_arrivals(instance, body, now: Time.current)
    return unless body['event'].to_s == 'messages.upsert'

    data = body['data']
    lags = Array.wrap(data.is_a?(Hash) && data.key?('messages') ? data['messages'] : data).filter_map do |m|
      next unless m.is_a?(Hash) && m.dig('key', 'fromMe') != true && m.dig('key', 'remoteJid') != 'status@broadcast'

      ts = m['messageTimestamp'].to_i
      now.to_i - ts if ts.positive?
    end
    on_time = lags.any? { |lag| lag <= ON_TIME }
    late = lags.count { |lag| lag > LATE && lag <= LATE_MAX_AGE }
    return if !on_time && late.zero?

    # A busy number arrives on time many times a minute: written once a minute.
    return if late.zero? && read_state(instance)['on_time_at'].to_i > now.to_i - 60

    update_state(instance) do |seen|
      seen['on_time_at'] = now.to_i if on_time
      seen['late'] = (Array(seen['late']).select { |t| t > now.to_i - LAG_WINDOW } + [now.to_i] * late).last(100)
    end
  end

  # { on_time_at: Time or nil, late: [Times within LAG_WINDOW] }
  def self.arrivals(instance, now: Time.current)
    seen = read_state(instance)
    { on_time_at: (Time.zone.at(seen['on_time_at']) if seen['on_time_at']),
      late: Array(seen['late']).select { |t| t > now.to_i - LAG_WINDOW }.map { |t| Time.zone.at(t) } }
  end

  # Arrivals and the last restart are kept in a small JSON file per instance
  # under storage/, not Rails.cache: every tenant switch clears the whole
  # cache (ApplicationRecord.set_connection), which on production is many
  # times an hour, so neither an hour of arrivals nor RESTART_EVERY held.
  # Writes take an exclusive lock (Passenger runs several processes).
  def self.state_path(instance)
    Rails.root.join('storage', 'whatsapp', 'health', "#{instance.to_s.gsub(/[^A-Za-z0-9_-]/, '')}.json")
  end

  def self.read_state(instance)
    file = state_path(instance)
    File.file?(file) ? JSON.parse(File.read(file)) : {}
  rescue JSON::ParserError, SystemCallError
    {}
  end

  def self.update_state(instance)
    file = state_path(instance)
    FileUtils.mkdir_p(file.dirname)
    File.open(file, File::RDWR | File::CREAT, 0o640) do |f|
      f.flock(File::LOCK_EX)
      seen = begin
        JSON.parse(f.read.presence || '{}')
      rescue JSON::ParserError
        {}
      end
      yield seen
      f.rewind
      f.write(JSON.generate(seen))
      f.flush
      f.truncate(f.pos)
    end
  end

  # { number_id => newest received sent_at } within WINDOW. Through the
  # (company, from_me, sent_at) index: only the window's rows are read.
  def self.last_received(numbers, now: Time.current)
    WhatsappMessage.where(company: numbers.map(&:company).uniq, from_me: false, sent_at: (now - WINDOW)..now)
                   .where(whatsapp_number_id: numbers.map(&:id))
                   .group(:whatsapp_number_id).maximum(:sent_at)
                   .transform_values { |t| t.is_a?(Time) ? t : Time.zone.parse(t.to_s) }
  end

  # A number that has never received anything (just linked, or never used)
  # is not quiet, only new.
  def self.received_before?(number, last_in)
    return true if last_in

    WhatsappMessage.where(company: number.company, from_me: false, whatsapp_number_id: number.id).exists?
  end

  # Drops the number's connection to WhatsApp and opens it again with the
  # keys the gateway holds: no QR code, the phone is not involved, and only
  # this number is touched. Recorded, so the page can say it was tried.
  def self.restart!(number, now: Time.current)
    number.gateway.restart
    update_state(number.instance) { |state| state['restarted_at'] = now.to_i }
    now
  end

  def self.restarted_at(number)
    at = read_state(number.instance)['restarted_at']
    Time.zone.at(at) if at
  end

  # Whether the job may restart number again now (every: RESTART_EVERY for
  # a quiet number, LAG_RESTART_EVERY for a lagging one).
  def self.restart_due?(number, now: Time.current, every: RESTART_EVERY)
    last = restarted_at(number)
    last.nil? || last < now - every
  end
end
