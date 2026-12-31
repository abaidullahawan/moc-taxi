# frozen_string_literal: true

# Live updates for the WhatsApp chat dock, instead of polling:
#
#   WhatsApp → Evolution ──webhook──▶ POST /whatsapp-events (WhatsappEventsEndpoint)
#                                        └─ broadcast ─▶ WhatsappChatChannel ─▶ the dock
#
# Evolution POSTs each new message, tick and connection change to the app
# (EvolutionApi#set_webhook, registered by .ensure_webhook when the dock
# opens). The endpoint checks the per-instance secret header and broadcasts a
# small JSON event on that instance's stream; every open dock of that company
# receives it over ActionCable.
#
# Nothing on this path touches a tenant database: the webhook only saves the
# message into the central whatsapp_messages table (WhatsappMessage, its own
# connection). Switching tenant databases is
# process-wide (ApplicationRecord.set_connection), so neither the webhook nor
# the channel may do it: the dock is handed a signed ticket naming its
# company's instance (.ticket, from WhatsappChatsController#index), and the
# channel only verifies the signature.
#
#   EVOLUTION_WEBHOOK_URL  the app's base URL as the gateway reaches it, e.g.
#                          https://crm.example.com, or http://172.19.0.1:3000
#                          for a local Docker gateway. Unset = no live updates.
module WhatsappLive
  PATH = '/whatsapp-events'
  HEADER = 'X-Whatsapp-Token'
  # LABELS_*: the WhatsApp Business app's chat labels changing on the phone
  # (WhatsappLabels.changed); the dock then reloads its list.
  # GROUPS_UPSERT, GROUP_UPDATE: a group joined or renamed (WhatsappGroupNames).
  # Evolution's own spelling: one name it does not know and it refuses the
  # whole webhook (GROUPS_UPDATE did, 2026-12-17 to 12-31, so numbers linked
  # then had no live updates).
  # CONTACTS_UPSERT: the names saved in the phone (WhatsappPhonebook).
  # CALL: calls to the phone, and its call log (WhatsappPhoneCalls).
  EVENTS = %w[MESSAGES_UPSERT MESSAGES_UPDATE MESSAGES_DELETE SEND_MESSAGE CONNECTION_UPDATE LABELS_EDIT
              LABELS_ASSOCIATION GROUP_UPDATE GROUPS_UPSERT CONTACTS_UPSERT CALL].freeze
  TICKET_TTL = 24.hours

  module_function

  def enabled?
    ENV['EVOLUTION_WEBHOOK_URL'].present?
  end

  def webhook_url
    "#{ENV['EVOLUTION_WEBHOOK_URL'].to_s.chomp('/')}#{PATH}"
  end

  # The secret Evolution sends back in HEADER with each event for instance.
  def token(instance)
    OpenSSL::HMAC.hexdigest('SHA256', Rails.application.secret_key_base, "whatsapp-events:#{instance}")
  end

  def valid_token?(instance, given)
    instance.present? && given.present? && ActiveSupport::SecurityUtils.secure_compare(token(instance), given.to_s)
  end

  # Every event of instance, or with phone only that number's chat (a lead's
  # chat dock, for users who may not see the whole phone).
  def stream(instance, phone = nil)
    phone ? "whatsapp:#{instance}:#{phone}" : "whatsapp:#{instance}"
  end

  # A dock's permission to listen to instance (or only phone's chat on it),
  # signed by the server while it serves the (authenticated, tenant-scoped)
  # chat list.
  def ticket(instance, phone: nil)
    verifier.generate(phone ? { 'i' => instance, 'p' => phone } : instance, purpose: :whatsapp_live, expires_in: TICKET_TTL)
  end

  # The whole inbox's "All numbers" view (WhatsappChatsController#merged_index):
  # one ticket for every listed number's stream.
  def ticket_for_instances(instances)
    verifier.generate({ 'is' => Array(instances).map(&:to_s) }, purpose: :whatsapp_live, expires_in: TICKET_TTL)
  end

  # The streams ticket may hear: one, or one per number of an "All numbers"
  # ticket. Empty when the ticket is not valid.
  def streams_for_ticket(ticket)
    case (payload = verifier.verified(ticket.to_s, purpose: :whatsapp_live))
    when String then payload.present? ? [stream(payload)] : []
    when Hash
      if payload['is'].is_a?(Array)
        payload['is'].select { |i| i.is_a?(String) && i.present? }.uniq.map { |i| stream(i) }
      elsif payload['i'].present? && payload['p'].present?
        [stream(payload['i'], payload['p'])]
      else
        []
      end
    else []
    end
  rescue ArgumentError
    []
  end

  # The one stream a single-number ticket may hear, or nil.
  def stream_for_ticket(ticket)
    streams = streams_for_ticket(ticket)
    streams.first if streams.one?
  end

  # Points instance's webhook at this app unless it already is. Checked once
  # every 10 minutes per instance, and at once when EVENTS has changed; a
  # failure only costs the live updates. Also before a number is linked
  # (EvolutionApi#connect): the phone tells its saved names only then.
  def ensure_webhook(gateway)
    # An official number's events come from Meta's webhook, set on Meta.
    return true if gateway.respond_to?(:cloud?) && gateway.cloud?
    return false unless enabled?

    WhatsappCache.store.fetch("whatsapp-webhook/#{gateway.instance}/#{Digest::SHA1.hexdigest(EVENTS.join(','))[0, 8]}/#{webhook_url}", expires_in: 10.minutes) do
      current = gateway.webhook
      wanted = current.is_a?(Hash) && current['enabled'] && current['url'] == webhook_url &&
               (EVENTS - Array(current['events'])).empty? &&
               current.dig('headers', HEADER) == token(gateway.instance)
      gateway.set_webhook(url: webhook_url, headers: { HEADER => token(gateway.instance) }, events: EVENTS) unless wanted
      true
    end
  rescue EvolutionApi::Error => e
    Rails.logger.warn("WhatsappLive.ensure_webhook #{gateway.instance}: #{e.message}")
    false
  end

  # Turns one Evolution webhook body into what the dock needs, or nil.
  # WhatsappEventsEndpoint adds instance: to each, so a dock showing several
  # numbers at once knows which number's chat an event belongs to.
  #
  #   message     { type: 'message', jids:, phone:, message: <WhatsappInbox.message> }
  #   status      { type: 'status', jids:, phone:, id:, status: 'delivered' | 'read' | … }
  #   connection  { type: 'connection', state: 'open' | 'close' | 'connecting' }
  #   labels      { type: 'labels' }: a chat label changed on the phone
  #   changed     { type: 'changed', jids:, id: }: a reaction, edit or delete
  #               of message id; an open thread reloads to show it
  def event_for(body)
    data = body['data']
    case body['event'].to_s
    when 'messages.upsert', 'send.message'
      Array.wrap(data.is_a?(Hash) && data.key?('messages') ? data['messages'] : data)
           .filter_map { |m| message_event(m, body['instance']) || changed_event(m) }
    when 'messages.update'
      Array.wrap(data).filter_map { |u| status_event(u) }
    when 'messages.delete'
      Array.wrap(data).filter_map { |key| deleted_event(key) }
    when 'connection.update'
      data.is_a?(Hash) && data['state'].present? ? [{ type: 'connection', state: data['state'].to_s }] : []
    when 'labels.association', 'labels.edit'
      [{ type: 'labels' }]
    when WhatsappPhonebook::EVENT
      # Names saved on the phone (a list; a message's sender is one hash): the
      # dock reloads its list, as for a label.
      data.is_a?(Array) ? [{ type: 'labels' }] : []
    else
      []
    end
  end

  # instance: the number, for naming the sender and @mentions (WhatsappMentions).
  def message_event(raw, instance = nil)
    return unless raw.is_a?(Hash) && raw['key'].is_a?(Hash)

    jids = jids_of(raw['key']['remoteJid'], raw['key']['remoteJidAlt'])
    return if jids.empty?

    message = WhatsappInbox.message(raw, WhatsappMentions.cached_labels(instance, raw))
    return unless message

    phone = jids.filter_map { |j| WhatsappInbox.phone_of(j) }.first
    name = raw['pushName'] if raw['key']['fromMe'] != true && WhatsappInbox.real_name?(raw['pushName'], jids.first)
    { type: 'message', jids: jids, phone: phone, name: name, message: message }
  end

  # A reaction, edit or "delete for everyone" (in older stores) names the
  # message it changes; nil for anything else.
  def changed_event(raw)
    return unless raw.is_a?(Hash) && raw['key'].is_a?(Hash) && raw['message'].is_a?(Hash)

    body = raw['message']
    proto = body['protocolMessage'] || body.dig('editedMessage', 'message', 'protocolMessage')
    target = body.dig('reactionMessage', 'key', 'id') ||
             body.dig('secretEncryptedMessage', 'targetMessageKey', 'id') ||
             (proto.dig('key', 'id') if proto.is_a?(Hash))
    jids = jids_of(raw['key']['remoteJid'], raw['key']['remoteJidAlt'])
    { type: 'changed', jids: jids, id: target.to_s } if target.present? && jids.any?
  end

  # Evolution's messages.delete carries the deleted message's key.
  def deleted_event(key)
    key = key['key'] if key.is_a?(Hash) && key['key'].is_a?(Hash)
    return unless key.is_a?(Hash) && key['id'].present?

    jids = jids_of(key['remoteJid'], key['remoteJidAlt'])
    { type: 'changed', jids: jids, id: key['id'].to_s } if jids.any?
  end

  def status_event(raw)
    return unless raw.is_a?(Hash)

    status = WhatsappInbox::STATUS[raw['status'].to_s]
    id = raw['keyId'].presence || raw.dig('key', 'id')
    jids = jids_of(raw['remoteJid'] || raw.dig('key', 'remoteJid'), raw['remoteJidAlt'])
    phone = jids.filter_map { |j| WhatsappInbox.phone_of(j) }.first
    { type: 'status', jids: jids, phone: phone, id: id, status: status } if status && id
  end

  # Something one dock did that the others should show now (WhatsappPinning),
  # sent as a webhook event is: to the number's docks, and to those limited to
  # that phone's chat.
  def announce(instance, event)
    event = event.merge(instance: instance)
    ActionCable.server.broadcast(stream(instance), event)
    ActionCable.server.broadcast(stream(instance, event[:phone]), event) if event[:phone]
  end

  # Warns (once per 5 minutes per instance) when an instance's connection
  # flips more than FLAP_LIMIT times a minute. That is Evolution holding two
  # connections on one WhatsApp session: WhatsApp drops each in turn
  # ("conflict: replaced") and they reconnect forever, about once a second.
  # Seen after the gateway container was stopped and started (2026-10-21).
  # Restarting the container ends it. Counted in this process only (no cache
  # or database on this path, see above), which is enough to notice.
  FLAP_LIMIT = 10
  FLAPS = Hash.new { |h, k| h[k] = [] }
  FLAP_WARNED = {}
  FLAP_LOCK = Mutex.new

  def note_connection(instance)
    now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    FLAP_LOCK.synchronize do
      times = FLAPS[instance]
      times << now
      times.reject! { |t| now - t > 60 }
      return if times.size <= FLAP_LIMIT || (FLAP_WARNED[instance] && now - FLAP_WARNED[instance] < 300)

      FLAP_WARNED[instance] = now
    end
    Rails.logger.warn(
      "[WhatsappEvents] #{instance}: the WhatsApp connection is flapping (#{FLAPS[instance].size} changes in a minute). " \
      'The gateway is holding two connections on one session ("conflict: replaced" in its log). ' \
      'Restart it: docker restart evolution-evolution-api-1'
    )
  end

  def jids_of(*candidates)
    candidates.map(&:to_s).select { |j| j.match?(WhatsappInbox::JID) }.uniq
  end

  def verifier
    Rails.application.message_verifier(:whatsapp_live)
  end
end
