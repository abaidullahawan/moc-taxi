# frozen_string_literal: true

# The WhatsApp Business app's chat labels ("DRIVERS GROUP", "INVOICE", ...)
# in the dock: which labels the number has (.catalog) and which chats carry
# them (.for_jids), for the list's label chips and filters, and putting one
# on or off a chat (.set!), which the phone shows too.
#
# The phone stays the owner: Evolution 2.3.7 has no call to create, rename or
# colour a label, so new ones are made in the WhatsApp Business app and show
# here within TTL (or at once with the labels webhook, WhatsappLive::EVENTS).
#
# findChats does not say which labels a chat has, so each chat is asked once
# (EvolutionApi#chat_labels, one request each, POOL at a time) and remembered.
# The labels webhook updates what is remembered as the phone changes it
# (.changed), so with the webhook on a chat's labels are kept LIVE_TTL, and
# only TTL without it. A label chip looks through thousands of chats
# (WhatsappChatsController#labelled): read every TTL, that was thousands of
# requests on most clicks.
module WhatsappLabels
  TTL = 10.minutes
  LIVE_TTL = 6.hours
  KEEP = 7.days
  POOL = 16
  # WhatsApp's own list filters. On a personal account WhatsApp syncs them
  # as labels; the dock has Unread and Groups chips of its own already.
  BUILT_IN = %w[Unread Groups Favorites].freeze
  # WhatsApp's label colours are an index into its palette.
  COLORS = 20

  module_function

  def catalog_key(instance)
    "whatsapp-labels/#{instance}/catalog"
  end

  def chats_key(instance)
    "whatsapp-labels/#{instance}/chats"
  end

  # [{ id:, name:, color: 0..19 }], by name.
  def catalog(gateway)
    WhatsappCache.store.fetch(catalog_key(gateway.instance), expires_in: TTL) do
      gateway.labels.filter_map do |l|
        name = l['name'].to_s.strip
        next if name.blank? || BUILT_IN.include?(name) || l['id'].blank?

        { id: l['id'].to_s, name: name, color: l['color'].to_i % COLORS }
      end.sort_by { |l| l[:name].downcase }
    end
  end

  # How long a chat's remembered labels are trusted.
  def fresh_for
    WhatsappLive.enabled? ? LIVE_TTL : TTL
  end

  # { jid => [label ids] } for jids. Remembered as { jid => [ids, read at] };
  # those unknown or older than .fresh_for are read from the gateway. A jid
  # the gateway fails on is left out this time, and asked again next time.
  # With deadline: (a monotonic clock time) reading stops then, and the jids
  # not read yet are left out too; .for_jids_until says how many.
  def for_jids(gateway, jids, deadline: nil)
    for_jids_until(gateway, jids, deadline: deadline).first
  end

  # [{ jid => [label ids] }, jids not read for want of time].
  def for_jids_until(gateway, jids, deadline: nil)
    jids = Array(jids).map(&:to_s).reject(&:blank?).uniq
    return [{}, 0] if jids.empty?

    key = chats_key(gateway.instance)
    known = WhatsappCache.store.read(key) || {}
    fresh_after = (Time.current - fresh_for).to_i
    missing = jids.reject { |jid| known[jid] && known[jid][1].to_i > fresh_after }
    left = 0
    if missing.any?
      read, left = fetch(gateway, missing, deadline: deadline)
      if read.any?
        at = Time.current.to_i
        known = (WhatsappCache.store.read(key) || {}).merge(read.transform_values { |ids| [ids, at] })
        WhatsappCache.store.write(key, known, expires_in: KEEP)
      end
    end
    # A stale answer still counts while its fresh one waits for time.
    [jids.each_with_object({}) { |jid, out| out[jid] = known[jid][0] if known[jid] }, left]
  end

  def now
    Process.clock_gettime(Process::CLOCK_MONOTONIC)
  end

  # [the gateway's answer for each of jids, how many were not asked], POOL
  # requests at a time, in jids' order, none started after deadline but a
  # first one per thread.
  def fetch(gateway, jids, deadline: nil)
    queue = Queue.new
    jids.each { |jid| queue << jid }
    found = {}
    lock = Mutex.new
    threads = Array.new([POOL, jids.size].min) do
      Thread.new do
        # Each thread asks at least once, so every round moves on.
        started = false
        loop do
          break if started && deadline && now > deadline

          started = true

          jid = begin
            queue.pop(true)
          rescue ThreadError
            break
          end
          ids = begin
            gateway.chat_labels(jid)
          rescue EvolutionApi::Error => e
            Rails.logger.warn("[WhatsappLabels] #{gateway.instance} #{jid}: #{e.message}")
            next
          end
          lock.synchronize { found[jid] = ids }
        end
      end
    end
    # The threads only make HTTP calls; let them load code meanwhile.
    ActiveSupport::Dependencies.interlock.permit_concurrent_loads { threads.each(&:join) }
    [found, queue.size]
  end

  # Puts label_id on the chat (or with add: false takes it off), on the
  # phone too, and remembers it for every address of the chat. Returns the
  # chat's label ids.
  def set!(gateway, jids, label_id, add:, number:)
    gateway.set_label(number, label_id, add: add)
    jids = Array(jids).map(&:to_s).reject(&:blank?)
    current = for_jids(gateway, jids).values.flatten.uniq
    ids = add ? (current | [label_id.to_s]) : (current - [label_id.to_s])
    remember(gateway.instance, jids, ids)
    ids
  end

  def remember(instance, jids, ids)
    key = chats_key(instance)
    known = WhatsappCache.store.read(key) || {}
    at = Time.current.to_i
    jids.each { |jid| known[jid] = [ids, at] }
    WhatsappCache.store.write(key, known, expires_in: KEEP)
  end

  # The labels webhook (WhatsappEventsEndpoint): a label put on or taken off
  # a chat on the phone, or a label made, renamed or deleted there.
  def changed(instance, body)
    data = body['data'].is_a?(Hash) ? body['data'] : {}
    case body['event'].to_s
    when 'labels.association'
      jid = data['chatId'].to_s
      label = data['labelId'].to_s
      key = chats_key(instance)
      known = WhatsappCache.store.read(key) || {}
      # Not remembered yet: the next list load reads it whole.
      return unless jid.present? && label.present? && known[jid]

      ids = data['type'].to_s == 'remove' ? known[jid][0] - [label] : known[jid][0] | [label]
      remember(instance, [jid], ids)
    when 'labels.edit'
      WhatsappCache.store.delete(catalog_key(instance))
    end
  end
end
