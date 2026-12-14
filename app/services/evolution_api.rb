# frozen_string_literal: true

# Client for Evolution API (github.com/EvolutionAPI/evolution-api), the
# self-hosted WhatsApp gateway behind "Send PDF on WhatsApp".
#
# Unofficial: Evolution drives a linked WhatsApp device (Baileys), the same way
# WhatsApp Web does, so it can send files from a company's own number with no
# Meta business account or templates. WhatsApp's terms do not allow that, and
# a number that sends in bulk can be banned. One message per click is the
# intended use.
#
# Each company (tenant database) pairs one or more numbers with a QR code on
# Settings → WhatsApp, each as an Evolution "instance" (WhatsappNumber). The
# company's first number is the one named after the tenant (see
# .instance_name); later ones add a suffix. The app keeps no copy of the
# pairing; Evolution holds the session.
#
#   EVOLUTION_API_URL              e.g. http://127.0.0.1:8080
#   EVOLUTION_API_KEY              Evolution's AUTHENTICATION_API_KEY (global)
#   EVOLUTION_INSTANCE_PREFIX      optional, default "mocpos"; keeps dev and
#                                  prod instances apart on a shared server
class EvolutionApi
  include HTTParty
  default_timeout 30

  class Error < StandardError; end
  # The gateway is not set up in this environment (no URL / key).
  class NotConfigured < Error; end

  def self.configured?
    ENV['EVOLUTION_API_URL'].present? && ENV['EVOLUTION_API_KEY'].present?
  end

  # The instance a tenant's number is paired as. tenant is the request's
  # connection key (Thread.current[:ar_connection_key]), e.g.
  # :production_one_stop, so two companies never share a number by accident.
  def self.instance_name(tenant)
    prefix = ENV['EVOLUTION_INSTANCE_PREFIX'].presence || 'mocpos'
    "#{prefix}-#{tenant.to_s.gsub(/[^A-Za-z0-9_-]/, '')}"
  end

  def initialize(instance)
    raise NotConfigured, 'The WhatsApp gateway is not configured on this server.' unless self.class.configured?

    @instance = instance
    @base     = ENV['EVOLUTION_API_URL'].chomp('/')
  end

  attr_reader :instance

  # 'open' (paired and online), 'connecting' (waiting for the QR scan),
  # 'close' (logged out), or nil when the instance does not exist yet.
  def state
    response = request(:get, "/instance/connectionState/#{instance}", allow_missing: true)
    response&.dig('instance', 'state') || response&.dig('state')
  end

  def connected?
    state == 'open'
  end

  # Starts pairing: creates the instance if it is missing, and returns the QR
  # to scan as { qr: "data:image/png;base64,...", pairing_code: }. Called
  # again while the QR is on screen it returns a fresh one (they expire).
  def connect
    create unless state
    sync_full_history
    data = request(:get, "/instance/connect/#{instance}")
    WhatsappHistoryJob.relinked!(instance)
    { qr: data['base64'], pairing_code: data['pairingCode'] }
  end

  # The instance settings Evolution's /settings/set requires, with its own
  # defaults. syncFullHistory is the one this app turns on (#sync_full_history).
  SETTINGS = { 'rejectCall' => false, 'msgCall' => '', 'groupsIgnore' => false, 'alwaysOnline' => false,
               'readMessages' => false, 'readStatus' => false, 'syncFullHistory' => false,
               'wavoipToken' => '' }.freeze

  # Asks WhatsApp for the phone's whole chat history when it links, not just
  # the recent slice it sends by default (Evolution's syncFullHistory, off
  # unless set). It is read when pairing starts, so it must be on before the
  # QR is shown; a number linked without it keeps only what it got then, until
  # it is unlinked and linked again. Instances made before this have it off.
  # A failure here never blocks linking.
  def sync_full_history
    current = request(:get, "/settings/find/#{instance}", allow_missing: true)
    current = {} unless current.is_a?(Hash)
    return if current['syncFullHistory'] == true

    settings = SETTINGS.merge(current.slice(*SETTINGS.keys).compact).merge('syncFullHistory' => true)
    request(:post, "/settings/set/#{instance}", body: settings)
  rescue Error => e
    Rails.logger.warn("[EvolutionApi] #{instance}: full history not turned on: #{e.message}")
  end

  # Unlinks the device. The instance stays, so connecting again only needs a scan.
  #
  # Nothing to do when no phone is on it: Evolution answers 400 "instance is
  # not connected" to logging out a 'close' instance (never linked, or already
  # unlinked), which made Remove and Unlink fail on every "Not linked" number.
  # The state is checked first; the 400 is still tolerated in case the phone
  # drops off between the two calls.
  def logout
    current = state
    return if current.nil? || current == 'close'

    request(:delete, "/instance/logout/#{instance}", allow_missing: true)
  rescue Error => e
    raise unless e.message.include?('is not connected')
  end

  # Removes the instance from the gateway altogether (WhatsappNumber#destroy).
  def delete_instance
    request(:delete, "/instance/delete/#{instance}", allow_missing: true)
  end

  # .instances, remembered for INSTANCES_TTL, for the screens that only need to
  # know which numbers are linked (the lead page's WhatsApp card, the chat
  # dock). Each of their loads asked the gateway, usually in 0.4 s but up to
  # 17 s when it is busy, while the app's only web worker waited. Settings →
  # WhatsApp reads it live and stores what it read; a connection change on the
  # gateway (its webhook) and Unlink / Remove clear it. In SharedCache, not
  # Rails.cache, which a company switch empties.
  INSTANCES_TTL = 2.minutes
  INSTANCES_CACHE_KEY = 'evolution-api/instances'

  def self.cached_instances
    found = SharedCache.read(INSTANCES_CACHE_KEY)
    return found.transform_values { |info| info.transform_keys(&:to_sym) } if found.is_a?(Hash)

    instances.tap { |states| remember_instances(states) }
  end

  def self.remember_instances(states)
    SharedCache.write(INSTANCES_CACHE_KEY, states, expires_in: INSTANCES_TTL)
  end

  def self.forget_instances
    SharedCache.delete(INSTANCES_CACHE_KEY)
  end

  # Every instance on the gateway, as { name => { state:, phone:, profile_name: } }:
  # one request for a page listing several numbers, instead of one
  # connectionState each. Reads both Evolution v2's flat rows and v1's
  # { instance: { … } } ones.
  def self.instances
    Array(new(nil).send(:request, :get, '/instance/fetchInstances')).each_with_object({}) do |row, found|
      next unless row.is_a?(Hash)

      data = row['instance'].is_a?(Hash) ? row['instance'] : row
      name = data['name'] || data['instanceName']
      next if name.blank?

      owner = (data['ownerJid'] || data['owner']).to_s
      found[name] = {
        state: data['connectionStatus'] || data['status'] || data['state'],
        phone: owner[/\A(\d{6,15})(?::\d+)?@/, 1],
        profile_name: data['profileName'].presence
      }
    end
  end

  # Whether number (international digits) has a WhatsApp account: true, false,
  # or nil when Evolution gives no answer for it. Goes through the linked
  # device, so check one number per click; looking up many numbers at once is
  # what gets a number banned.
  def on_whatsapp?(number)
    results = Array(request(:post, "/chat/whatsappNumbers/#{instance}", body: { numbers: [number] }))
    result = results.find { |r| r.is_a?(Hash) && r['number'].to_s.delete('^0-9') == number.to_s } || results.first
    result['exists'] if result.is_a?(Hash) && result.key?('exists')
  end

  # The same lookup for a list page's numbers in one request: { number =>
  # true/false } for each number Evolution answered for. Callers cache the
  # answers (WhatsappLedger.on_whatsapp), so a number is looked up about once
  # a week, not on every page view.
  def whatsapp_numbers(numbers)
    numbers = Array(numbers).map(&:to_s).uniq
    return {} if numbers.empty?

    results = Array(request(:post, "/chat/whatsappNumbers/#{instance}", body: { numbers: numbers }))
    results.each_with_object({}) do |r, found|
      next unless r.is_a?(Hash) && r.key?('exists')

      digits = r['number'].to_s.delete('^0-9')
      found[digits] = r['exists'] == true if numbers.include?(digits)
    end
  end

  # number: international digits only ("923001234567").
  def send_document(number:, pdf:, file_name:, caption: nil)
    send_media(number: number, data: pdf, mimetype: 'application/pdf', file_name: file_name, caption: caption)
  end

  # mediatype: 'image' or 'document'. number may also be a chat's jid.
  def send_media(number:, data:, mimetype:, file_name:, caption: nil, mediatype: 'document')
    request(:post, "/message/sendMedia/#{instance}", body: {
      number: number,
      mediatype: mediatype,
      mimetype: mimetype,
      fileName: file_name,
      caption: caption.presence,
      media: Base64.strict_encode64(data)
    }.compact, timeout: 120)
  end

  # The instance's webhook: { 'url', 'enabled', 'events', 'headers', … } or nil.
  def webhook
    request(:get, "/webhook/find/#{instance}", allow_missing: true)
  end

  # Sends the instance's events to url as one JSON POST each (WhatsappLive).
  def set_webhook(url:, headers:, events:)
    request(:post, "/webhook/set/#{instance}", body: {
      webhook: { enabled: true, url: url, headers: headers, events: events, byEvents: false, base64: false }
    })
  end

  # A stored message's photo, video, voice note or document, downloaded from
  # WhatsApp by Evolution: { 'base64', 'mimetype', 'fileName', … }.
  def media(message_id)
    request(:post, "/chat/getBase64FromMediaMessage/#{instance}", body: {
      message: { key: { id: message_id } }, convertToMp4: false
    }, timeout: 90)
  end

  # { "1800…@lid" => "923001234567" } for the private LIDs whose phone
  # Evolution knows. The answers come from Evolution's own cache
  # (DATABASE_SAVE_IS_ON_WHATSAPP), which learns a LID's phone from the
  # messages that carry both; LIDs are never looked up on WhatsApp itself, so
  # asking for many at once is safe. LIDs it has not learnt are left out.
  def lid_phones(lids)
    lids = Array(lids).map(&:to_s).select { |l| l.end_with?('@lid') }.uniq
    return {} if lids.empty?

    Array(request(:post, "/chat/whatsappNumbers/#{instance}", body: { numbers: lids })).each_with_object({}) do |r, found|
      next unless r.is_a?(Hash)

      phone = r['jid'].to_s[/\A(\d{6,15})@s\.whatsapp\.net\z/, 1]
      lid = lids.find { |l| l == r['number'].to_s || l.split('@').first == r['number'].to_s.split('@').first }
      found[lid] = phone if lid && phone
    end
  end

  # ── WhatsApp chat dock (WhatsappChatsController) ──────────────────────────
  # These read Evolution's own message store, so they come back empty unless
  # the gateway saves messages (DATABASE_SAVE_DATA_NEW_MESSAGE / _HISTORIC /
  # _CHATS / _CONTACTS, see doc/evolution-api.docker-compose.yml). Chats from
  # before those were turned on only appear once the number is linked again.

  # The latest chats, newest first, as Evolution's findChats returns them.
  def chats(limit: 60)
    Array(request(:post, "/chat/findChats/#{instance}", body: { take: limit })).select { |c| c.is_a?(Hash) }
  end

  # One chat's messages, newest first; page 1 is the latest per messages.
  #
  # Matches the jid as either key.remoteJid or key.remoteJidAlt. WhatsApp now
  # files many chats under a private LID ("1800…@lid") with the phone jid in
  # remoteJidAlt, so a phone jid alone would miss them.
  def messages(remote_jid, page: 1, per: 40)
    data = request(:post, "/chat/findMessages/#{instance}", body: {
      where: { key: { remoteJid: remote_jid, remoteJidAlt: remote_jid } }, page: page, offset: per
    })
    Array(data.dig('messages', 'records')).select { |m| m.is_a?(Hash) }
  end

  # The saved contacts, for names: [{ remoteJid:, pushName:, profilePicUrl: }].
  def contacts
    Array(request(:post, "/chat/findContacts/#{instance}", body: { where: {} })).select { |c| c.is_a?(Hash) }
  end

  # number: international digits, or a chat's jid (Evolution accepts both).
  def send_text(number:, text:)
    request(:post, "/message/sendText/#{instance}", body: { number: number, text: text })
  end

  # keys: [{ remoteJid:, fromMe:, id: }] of the messages to mark read.
  def mark_read(keys)
    return if keys.blank?

    request(:post, "/chat/markMessageAsRead/#{instance}", body: { readMessages: keys })
  end

  private

  def create
    request(:post, '/instance/create', body: {
      instanceName: instance, integration: 'WHATSAPP-BAILEYS', qrcode: true, syncFullHistory: true
    })
  end

  def request(verb, path, body: nil, allow_missing: false, timeout: nil)
    options = { headers: { 'apikey' => ENV['EVOLUTION_API_KEY'], 'Content-Type' => 'application/json' } }
    options[:body] = body.to_json if body
    options[:timeout] = timeout if timeout
    response = self.class.public_send(verb, "#{@base}#{path}", options)
    return nil if allow_missing && response.code == 404
    raise Error, error_message(response) unless response.success?

    parsed = response.parsed_response
    parsed.is_a?(Hash) || parsed.is_a?(Array) ? parsed : {}
  rescue Errno::ECONNREFUSED, Errno::EHOSTUNREACH, SocketError, Net::OpenTimeout, Net::ReadTimeout => e
    raise Error, "The WhatsApp gateway could not be reached (#{e.class.name.demodulize})."
  end

  # Evolution answers { status:, error:, response: { message: [...] } }. A
  # number with no WhatsApp account comes back as message: [{ exists: false, number: }].
  def error_message(response)
    body = response.parsed_response
    messages = body.is_a?(Hash) ? Array(body.dig('response', 'message') || body['message'] || body['error']).flatten : []
    missing = messages.find { |m| m.is_a?(Hash) && m['exists'] == false }
    return "+#{missing['number']} is not on WhatsApp." if missing

    detail = messages.map { |m| m.is_a?(Hash) ? m.to_json : m }.join(', ').truncate(200).presence || response.message
    "WhatsApp gateway error #{response.code}: #{detail}"
  end
end
