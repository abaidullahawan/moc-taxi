# frozen_string_literal: true

# "Save older media" on Settings → WhatsApp: goes back over one number's
# chats and saves the files sent before saving began (WhatsappMediaFile),
# a few at a time, without linking the phone again. Documents first, then
# photos, voice notes and videos, newest first within each, and only as far
# back as each kind is kept (WhatsappMediaFile.keep_days).
#
# For a file WhatsApp has dropped from its servers, the gateway asks the
# linked phone to send it again (media re-upload request). Evolution 2.3.7's
# Baileys never sends that request on its own (it misreads the 404), so the
# gateway needs the doc/evolution/media-reupload.cjs add-on; without it every
# file older than a few weeks comes back gone. One the phone no longer has,
# or asked while the phone is offline, is marked gone and tried again on a
# later run (WhatsappMediaFile::MAX_ATTEMPTS).
#
# Gentle on the phone and the gateway: BATCH files per job, then the next job
# GAP seconds later (WhatsappMediaBackfillJob); at most PER_DAY files a day;
# only within WHATSAPP_MEDIA_BACKFILL_HOURS when that is set ("22-7",
# Pakistan time); and it waits while the phone is not linked. A run can be
# limited to a first few files, to try it out.
#
# When a full run is done, WhatsappMediaPruneJob starts a short one every
# night for what came in since (auto), so files are saved while WhatsApp
# still has them.
#
# The run's state lives on the number (whatsapp_numbers.media_backfill, JSON).
# Each run has a token: a job whose token is no longer the number's stops,
# so Pause, or starting again, ends the old chain of jobs, and a job only
# writes its progress while its run is still the current one.
module WhatsappMediaBackfill
  # Evolution message types, gone through in this order.
  STEPS = [
    %w[documentMessage document], %w[documentWithCaptionMessage document], %w[imageMessage image],
    %w[audioMessage audio], %w[videoMessage video], %w[ptvMessage video]
  ].freeze
  # An official number's media, from the app's own copy of its messages.
  CLOUD_STEPS = [%w[document document], %w[image image], %w[audio audio], %w[video video]].freeze
  PER_PAGE = 50
  BATCH = 5
  BUDGET = 45 # seconds a job may spend
  GAP = 3 # seconds between jobs; WHATSAPP_MEDIA_BACKFILL_GAP
  PER_DAY = 2000 # WHATSAPP_MEDIA_BACKFILL_PER_DAY
  OFFLINE_WAIT = 15.minutes
  OFFLINE_GIVE_UP = 3.days
  ERRORS_IN_A_ROW = 5
  ERROR_WAIT = 15.minutes
  STALE = 1.hour
  LIMITS = [50, 500].freeze
  GONE = /fetch stream|mmg\.whatsapp\.net|media.*(not found|expired)|no longer available|not of the media type|404|410/i

  module_function

  # Whether the number's card can offer it: the store is set up and the
  # column exists (the migration has run).
  def available?(number)
    WhatsappMediaStore.enabled? && number.has_attribute?(:media_backfill)
  end

  def state(number)
    value = number.has_attribute?(:media_backfill) ? number.media_backfill : nil
    value = JSON.parse(value) if value.is_a?(String)
    value.is_a?(Hash) ? value : {}
  rescue JSON::ParserError
    {}
  end

  # Starts a run from the newest files. limit: stop after this many saved
  # (a trial); since: only files sent after it (the nightly top-up).
  def start!(number, groups: false, limit: nil, since: nil, auto: limit.nil?)
    previous = state(number)
    now = Time.current.iso8601
    run = {
      'state' => 'running', 'run' => SecureRandom.hex(6), 'groups' => groups ? true : false,
      'limit' => limit&.to_i, 'since' => since&.iso8601, 'auto' => auto ? true : false,
      'step' => 0, 'page' => 1, 'queue' => [], 'reached' => nil,
      'saved' => 0, 'gone' => 0, 'skipped' => 0, 'failed' => 0, 'errors' => 0,
      'started_at' => now, 'updated_at' => now, 'day' => previous['day'], 'day_count' => previous['day_count'].to_i
    }
    write!(number, run)
    WhatsappMediaBackfillJob.perform_later(number.id, run['run'])
    run
  end

  # Stops the run where it is; Resume carries on from there.
  def pause!(number, error: nil)
    run = state(number)
    return run if run.empty?

    # The queue is kept: it holds the files of the page being worked on,
    # which Resume carries on with.
    run = run.merge('state' => 'paused', 'run' => nil, 'next_at' => nil, 'error' => error,
                    'updated_at' => Time.current.iso8601)
    write!(number, run)
    run
  end

  def resume!(number)
    run = state(number)
    return start!(number) if run.empty? || run['state'] == 'done'

    run = run.merge('state' => 'running', 'run' => SecureRandom.hex(6), 'errors' => 0, 'error' => nil,
                    'next_at' => nil, 'offline_since' => nil, 'updated_at' => Time.current.iso8601)
    write!(number, run)
    WhatsappMediaBackfillJob.perform_later(number.id, run['run'])
    run
  end

  # Nightly (WhatsappMediaPruneJob): restarts a run whose jobs were lost (a
  # Sidekiq restart mid-job), and tops up each finished full run with what
  # came in since it started.
  def nightly!
    WhatsappNumber.find_each do |number|
      next unless available?(number)

      run = state(number)
      case run['state']
      when 'running', 'waiting'
        next if time(run['next_at'])&.future?

        resume!(number) if (time(run['updated_at']) || Time.zone.at(0)) < STALE.ago
      when 'done'
        next unless run['auto'] && run['limit'].nil?

        start!(number, groups: run['groups'], since: (time(run['started_at']) || 1.day.ago) - 1.day, auto: true)
      end
    rescue StandardError => e
      Rails.logger.warn("[WhatsappMediaBackfill] nightly #{number.instance}: #{e.class}: #{e.message}")
    end
  end

  # One job's worth: up to BATCH files, then the next job is queued.
  def work(number, token)
    run = state(number)
    return unless token.present? && run['run'] == token && %w[running waiting].include?(run['state'])
    return pause_with(number, token, run, 'Saving media is not set up on this server.') unless WhatsappMediaStore.enabled?

    now = Time.current
    today = now.in_time_zone(EmailSchedule::ZONE).to_date.iso8601
    run['day_count'] = 0 unless run['day'] == today
    run['day'] = today
    if run['day_count'].to_i >= per_day
      return later(number, token, run, now.in_time_zone(EmailSchedule::ZONE).tomorrow.beginning_of_day + 5.minutes,
                   "Saved #{per_day} files today; carries on after midnight.")
    end
    if (opens = window_opens(now))
      return later(number, token, run, opens, 'Waiting for the hours it is allowed to run.')
    end

    gateway = number.gateway
    return offline(number, token, run) unless connected?(gateway)

    run['offline_since'] = nil
    run['error'] = nil
    run['state'] = 'running'
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + BUDGET
    BATCH.times do
      item = next_item(number, gateway, run, deadline)
      return finish(number, token, run) if item.nil?
      break if item == :later

      case (outcome = save(number, gateway, item))
      when :saved
        run['saved'] += 1
        run['day_count'] = run['day_count'].to_i + 1
        run['errors'] = 0
      when :gone, :skipped
        run[outcome.to_s] += 1
        run['errors'] = 0
      when :failed
        run['failed'] += 1
        run['errors'] += 1
      when :store_error
        return pause_with(number, token, run, 'The file could not be written to the media store. Check its keys and bucket.')
      end
      run['reached'] = item['at']
      return finish(number, token, run) if run['limit'] && run['saved'] >= run['limit']
      break if run['day_count'].to_i >= per_day
      if run['errors'] >= ERRORS_IN_A_ROW
        return later(number, token, run, ERROR_WAIT.from_now, 'WhatsApp did not send several files in a row; trying again shortly.')
      end
      break if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
    end
    later(number, token, run, gap.seconds.from_now, nil, state: 'running')
  end

  # The next file to save, :later when this job's time is up, or nil when
  # every step is done. Lists the next page when the queue is empty.
  def next_item(number, gateway, run, deadline)
    loop do
      while (item = run['queue'].shift)
        # Saved meanwhile (opened in the dock while the run was paused).
        return item unless WhatsappMediaFile.stored.exists?(instance: number.instance, message_id: item['id'])
      end
      return nil if run['step'] >= steps(number).size
      return :later if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline

      fill(number, gateway, run)
    end
  end

  # Lists one page of the current step into the queue: only files still worth
  # saving, inside the keeping time, and moves on to the next page or step.
  def fill(number, gateway, run)
    type, kind = steps(number)[run['step']]
    cutoff = [time(run['since']), keep_cutoff(kind)].compact.max&.to_i
    items, more = list(number, gateway, type, kind, run['page'])
    older = cutoff && items.any? { |i| i['at'] < cutoff }
    items = items.select { |i| cutoff.nil? || i['at'] >= cutoff }
    items = items.reject { |i| i['group'] } unless run['groups']
    big, items = items.partition { |i| i['size'].to_i > WhatsappMediaFile.max_bytes }
    run['skipped'] += big.size
    known = WhatsappMediaFile.where(instance: number.instance, message_id: items.map { |i| i['id'] }).index_by(&:message_id)
    run['queue'] = items.select { |i| WhatsappMediaFile.wanted?(known[i['id']]) }
    if more && !older
      run['page'] += 1
    else
      run['step'] += 1
      run['page'] = 1
    end
  end

  # [items, more?] for one page: items are { id, jid, group, at, size, mime,
  # name, kind }.
  def list(number, gateway, type, kind, page)
    if number.cloud?
      rows = WhatsappMessage.where(whatsapp_number_id: number.id, kind: type, media: true).where.not(media_ref: nil)
                            .order(sent_at: :desc, id: :desc).offset((page - 1) * PER_PAGE).limit(PER_PAGE + 1).to_a
      items = rows.first(PER_PAGE).map do |row|
        { 'id' => row.message_id, 'jid' => row.remote_jid, 'group' => false, 'at' => row.sent_at.to_i,
          'size' => 0, 'mime' => nil, 'name' => row.file_name, 'kind' => kind }
      end
      return [items, rows.size > PER_PAGE]
    end

    found = gateway.media_messages(type, page: page, per: PER_PAGE)
    [found[:records].filter_map { |raw| item(raw, type, kind) }, page < found[:pages]]
  end

  def item(raw, type, kind)
    key = raw['key'].is_a?(Hash) ? raw['key'] : {}
    id = key['id'].to_s
    jid = key['remoteJid'].to_s
    return if id.blank? || jid.end_with?('@broadcast', '@newsletter')

    body = WhatsappInbox.unwrap(raw['message'].is_a?(Hash) ? raw['message'] : {})
    media = body[type]
    media = media.dig('message', 'documentMessage') if type == 'documentWithCaptionMessage' && media.is_a?(Hash)
    media = {} unless media.is_a?(Hash)
    { 'id' => id, 'jid' => jid, 'group' => jid.end_with?('@g.us'), 'at' => raw['messageTimestamp'].to_i,
      'size' => long(media['fileLength']), 'mime' => media['mimetype'], 'name' => media['fileName'], 'kind' => kind }
  end

  # Fetches and saves one file: :saved, :gone, :skipped, :failed or
  # :store_error.
  def save(number, gateway, item)
    at = Time.zone.at(item['at']) if item['at'].to_i.positive?
    media = gateway.media(item['id'])
    data = Base64.decode64(media['base64'].to_s)
    if data.empty?
      WhatsappMediaFile.missed!(number, item['id'], 'Empty file', gone: true, kind: item['kind'], chat_jid: item['jid'], message_at: at)
      return :gone
    end

    row = WhatsappMediaFile.keep!(number, item['id'], data,
                                  mime: media['mimetype'].presence || item['mime'], name: media['fileName'].presence || item['name'],
                                  kind: item['kind'], chat_jid: item['jid'], message_at: at)
    row&.status == 'stored' ? :saved : :skipped
  rescue WhatsappMediaStore::Error => e
    Rails.logger.warn("[WhatsappMediaBackfill] store: #{e.message}")
    :store_error
  rescue EvolutionApi::Error => e
    gone = e.message.match?(GONE)
    WhatsappMediaFile.missed!(number, item['id'], e.message, gone: gone, kind: item['kind'], chat_jid: item['jid'], message_at: at)
    gone ? :gone : :failed
  end

  def finish(number, token, run)
    run.merge!('state' => 'done', 'run' => nil, 'queue' => [], 'next_at' => nil, 'error' => nil,
               'finished_at' => Time.current.iso8601, 'updated_at' => Time.current.iso8601)
    save_if_current(number, token, run)
  end

  def offline(number, token, run)
    run['offline_since'] ||= Time.current.iso8601
    if time(run['offline_since']) < OFFLINE_GIVE_UP.ago
      return pause_with(number, token, run, 'Paused: the phone has not been linked for 3 days. Link it, then press Resume.')
    end

    later(number, token, run, OFFLINE_WAIT.from_now, 'Waiting for the phone to be linked.')
  end

  def pause_with(number, token, run, error)
    run.merge!('state' => 'paused', 'run' => nil, 'next_at' => nil, 'error' => error,
               'updated_at' => Time.current.iso8601)
    save_if_current(number, token, run)
  end

  # Saves the progress and queues the next job at `at`, while the run is
  # still the number's.
  def later(number, token, run, at, note, state: 'waiting')
    run.merge!('state' => state, 'error' => note, 'next_at' => (at.iso8601 if state == 'waiting'),
               'updated_at' => Time.current.iso8601)
    return unless save_if_current(number, token, run)

    WhatsappMediaBackfillJob.set(wait_until: at).perform_later(number.id, token)
  end

  def write!(number, run)
    WhatsappNumber.where(id: number.id).update_all(['media_backfill = ?', run.to_json])
    number.media_backfill = run
    number.clear_attribute_changes([:media_backfill])
  end

  # Writes run only if token is still the number's run (Pause has not been
  # pressed meanwhile). Returns whether it was.
  def save_if_current(number, token, run)
    saved = WhatsappNumber.where(id: number.id)
                          .where("JSON_UNQUOTE(JSON_EXTRACT(media_backfill, '$.run')) = ?", token)
                          .update_all(['media_backfill = ?', run.to_json]) == 1
    if saved
      number.media_backfill = run
      number.clear_attribute_changes([:media_backfill])
    end
    saved
  end

  def steps(number)
    number.cloud? ? CLOUD_STEPS : STEPS
  end

  def keep_cutoff(kind)
    days = WhatsappMediaFile.keep_days[kind]
    days&.days&.ago
  end

  def connected?(gateway)
    gateway.connected?
  rescue EvolutionApi::Error
    false
  end

  # When the allowed hours next open, or nil when now is inside them (or no
  # hours are set).
  def window_opens(now)
    from, to = ENV['WHATSAPP_MEDIA_BACKFILL_HOURS'].to_s.split('-', 2).map { |h| Integer(h, exception: false) }
    return if from.nil? || to.nil? || from == to

    local = now.in_time_zone(EmailSchedule::ZONE)
    inside = from < to ? (local.hour >= from && local.hour < to) : (local.hour >= from || local.hour < to)
    return if inside

    opens = local.change(hour: from % 24, min: 0, sec: 0)
    opens += 1.day if opens <= local
    opens
  end

  def per_day
    value = ENV['WHATSAPP_MEDIA_BACKFILL_PER_DAY'].to_i
    value.positive? ? value : PER_DAY
  end

  def gap
    value = ENV['WHATSAPP_MEDIA_BACKFILL_GAP'].to_i
    value.positive? ? value : GAP
  end

  # protobuf Long: a number, a string, or { low:, high: }.
  def long(value)
    case value
    when Hash then value['low'].to_i + (value['high'].to_i << 32)
    else value.to_i
    end
  end

  def time(value)
    Time.zone.parse(value.to_s) if value.present?
  rescue ArgumentError
    nil
  end

  # For the number's line on Settings → WhatsApp: { state:, text:, detail: }.
  def summary(number)
    run = state(number)
    return { state: 'idle', text: 'Older media not saved yet.' } if run.empty?

    counts = [("#{run['saved']} saved" if run['saved'].to_i.positive?),
              ("#{run['gone']} no longer on WhatsApp" if run['gone'].to_i.positive?),
              ("#{run['skipped']} skipped" if run['skipped'].to_i.positive?),
              ("#{run['failed']} failed" if run['failed'].to_i.positive?)].compact.join(' · ')
    step = steps(number)[run['step'].to_i]
    reached = Time.zone.at(run['reached']).in_time_zone(EmailSchedule::ZONE).strftime('%-d %b %Y') if run['reached'].to_i.positive?
    where = step && "#{WhatsappMediaFile::KIND_NAMES[step.last]}#{reached ? ", back to #{reached}" : ''}"
    text = case run['state']
           when 'running' then "Saving older media#{where ? " — #{where}" : ''}."
           when 'waiting' then run['error'].presence || 'Waiting.'
           when 'paused' then run['error'].presence || 'Paused.'
           when 'done'
             finished = time(run['finished_at'])&.in_time_zone(EmailSchedule::ZONE)&.strftime('%-d %b, %-l:%M %p')
             run['limit'] ? "Trial of #{run['limit']} files finished#{finished ? " on #{finished}" : ''}." : "Up to date#{finished ? " (last run #{finished})" : ''}."
           else 'Older media not saved yet.'
           end
    { state: run['state'], text: text, detail: counts.presence, groups: run['groups'] }
  end
end
