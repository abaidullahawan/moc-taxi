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
  EVENTS = %w[MESSAGES_UPSERT MESSAGES_UPDATE SEND_MESSAGE CONNECTION_UPDATE].freeze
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

  # The stream ticket may hear, or nil.
  def stream_for_ticket(ticket)
    case (payload = verifier.verified(ticket.to_s, purpose: :whatsapp_live))
    when String then stream(payload) if payload.present?
    when Hash then stream(payload['i'], payload['p']) if payload['i'].present? && payload['p'].present?
    end
  rescue ArgumentError
    nil
  end

  # Points instance's webhook at this app unless it already is. Checked once
  # every 10 minutes per instance; a failure only costs the live updates.
  def ensure_webhook(gateway)
    # An official number's events come from Meta's webhook, set on Meta.
    return true if gateway.respond_to?(:cloud?) && gateway.cloud?
    return false unless enabled?

    Rails.cache.fetch("whatsapp-webhook/#{gateway.instance}/#{webhook_url}", expires_in: 10.minutes) do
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
  #
  #   message     { type: 'message', jids:, phone:, message: <WhatsappInbox.message> }
  #   status      { type: 'status', jids:, phone:, id:, status: 'delivered' | 'read' | … }
  #   connection  { type: 'connection', state: 'open' | 'close' | 'connecting' }
  def event_for(body)
    data = body['data']
    case body['event'].to_s
    when 'messages.upsert', 'send.message'
      Array.wrap(data.is_a?(Hash) && data.key?('messages') ? data['messages'] : data).filter_map { |m| message_event(m) }
    when 'messages.update'
      Array.wrap(data).filter_map { |u| status_event(u) }
    when 'connection.update'
      data.is_a?(Hash) && data['state'].present? ? [{ type: 'connection', state: data['state'].to_s }] : []
    else
      []
    end
  end

  def message_event(raw)
    return unless raw.is_a?(Hash) && raw['key'].is_a?(Hash)

    jids = jids_of(raw['key']['remoteJid'], raw['key']['remoteJidAlt'])
    return if jids.empty?

    message = WhatsappInbox.message(raw)
    return unless message

    phone = jids.filter_map { |j| WhatsappInbox.phone_of(j) }.first
    name = raw['pushName'] if raw['key']['fromMe'] != true && WhatsappInbox.real_name?(raw['pushName'], jids.first)
    { type: 'message', jids: jids, phone: phone, name: name, message: message }
  end

  def status_event(raw)
    return unless raw.is_a?(Hash)

    status = WhatsappInbox::STATUS[raw['status'].to_s]
    id = raw['keyId'].presence || raw.dig('key', 'id')
    jids = jids_of(raw['remoteJid'] || raw.dig('key', 'remoteJid'), raw['remoteJidAlt'])
    phone = jids.filter_map { |j| WhatsappInbox.phone_of(j) }.first
    { type: 'status', jids: jids, phone: phone, id: id, status: status } if status && id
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
