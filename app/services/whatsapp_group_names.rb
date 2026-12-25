# frozen_string_literal: true

# Group names as WhatsApp gives them now. findChats names a group by its
# Chat record's name, which Evolution fills only when it first sees the group
# and never updates after (2.3.7: groups.update goes to the webhook, not to
# Chat). So 39 of the 85 groups on one production number had no name
# (2026-12-15), and groups renamed every day ("18 December trip detail") kept
# their first name for weeks (2026-12-17). Every group's subject is therefore
# asked of WhatsApp (EvolutionApi#group_info) and kept TTL; a group WhatsApp
# will not describe (left, removed) is asked again after MISS_TTL. A rename
# arrives at once through the webhook (.changed), and the Groups filter's
# list (fetchAllGroups) brings every subject at once (.remember).
#
# Asked a few at a time and only so many per list load (LOOKUPS), so a
# number with many groups names them over a few loads rather than holding
# one up. Callers list the groups with no name at all first.
module WhatsappGroupNames
  TTL = 6.hours
  # Spread over an hour, so a number's names do not all fall due on one load.
  TTL_SPREAD = 1.hour
  MISS_TTL = 1.hour
  LOOKUPS = 12
  POOL = 6
  EVENTS = %w[groups.update groups.upsert].freeze

  module_function

  # { group jid => subject } for those of jids known or found now.
  def for(gateway, jids)
    jids = jids.uniq
    return {} if jids.empty? || !gateway.is_a?(EvolutionApi)

    keys = jids.to_h { |jid| [jid, key(gateway.instance, jid)] }
    kept = WhatsappCache.store.read_multi(*keys.values)
    found = keys.filter_map { |jid, k| [jid, kept[k]] if kept.key?(k) }.to_h
    missing = (jids - found.keys).first(LOOKUPS)
    fresh = fetch(gateway, missing)
    missing.each do |jid|
      WhatsappCache.store.write(keys[jid], fresh[jid].to_s, expires_in: fresh[jid] ? ttl : MISS_TTL)
      found[jid] = fresh[jid].to_s
    end
    found.reject { |_, subject| subject.blank? }
  end

  # { group jid => subject } for those of jids already known; asks nobody
  # (search, which looks through every chat).
  def cached(instance, jids)
    keys = jids.uniq.to_h { |jid| [jid, key(instance, jid)] }
    return {} if keys.empty?

    kept = WhatsappCache.store.read_multi(*keys.values)
    keys.filter_map { |jid, k| [jid, kept[k]] if kept[k].present? }.to_h
  end

  # Keeps the subjects of a fetchAllGroups answer (raw groups), or of a
  # groups.update / groups.upsert webhook's data: [{ id:, subject:, … }]. An
  # update without subject (a description, a setting) changes nothing.
  def remember(instance, raw_groups)
    Array.wrap(raw_groups).each do |g|
      next unless g.is_a?(Hash)

      subject = g['subject'].to_s.strip
      jid = g['id'].to_s
      WhatsappCache.store.write(key(instance, jid), subject, expires_in: ttl) if subject.present? && jid.end_with?('@g.us')
    end
  end

  # From WhatsappEventsEndpoint, for every webhook body: a group renamed or
  # joined (WhatsappLive::EVENTS has GROUPS_UPDATE / GROUPS_UPSERT).
  def changed(instance, body)
    return unless EVENTS.include?(body['event'].to_s)

    remember(instance, body['data'])
  end

  def ttl
    TTL + rand(TTL_SPREAD.to_i)
  end

  def key(instance, jid)
    "whatsapp-group-name/#{instance}/#{jid}"
  end

  # { jid => subject }, POOL lookups at a time. A failed one is just missing.
  def fetch(gateway, jids)
    return {} if jids.empty?

    queue = Queue.new
    jids.each { |jid| queue << jid }
    found = {}
    lock = Mutex.new
    threads = Array.new([POOL, jids.size].min) do
      Thread.new do
        loop do
          jid = begin
            queue.pop(true)
          rescue ThreadError
            break
          end
          subject = begin
            gateway.group_info(jid)&.dig('subject').to_s.strip.presence
          rescue EvolutionApi::Error => e
            Rails.logger.info("[WhatsappGroupNames] #{gateway.instance} #{jid}: #{e.message.first(200)}")
            nil
          end
          lock.synchronize { found[jid] = subject } if subject
        end
      end
    end
    # The threads only make HTTP calls; let them load code meanwhile.
    ActiveSupport::Dependencies.interlock.permit_concurrent_loads { threads.each(&:join) }
    found
  end
end
