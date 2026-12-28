# frozen_string_literal: true

require 'net/http'

# Client for WhatsApp's official Cloud API (Meta), for a WhatsappNumber whose
# provider is 'cloud'. It answers to the same calls as EvolutionApi, so the
# chat dock, the lead card, the welcome message and "Send PDF on WhatsApp" use
# an official number the way they use a QR-linked one (WhatsappNumber#gateway).
#
# What differs from Evolution:
#   * Meta keeps no chat list or history to read back. Everything comes in on
#     the webhook (WhatsappCloudEvents) and is saved in WhatsappMessage, so
#     #chats and #messages read the app's own copy.
#   * Free text and files only go to someone who wrote in the last 24 hours;
#     outside that window Meta refuses (error 131047) and only an approved
#     template (#send_template) can start the conversation.
#   * There is no QR code, logout or webhook to set from here: the number is
#     registered on Meta, and its webhook is the app's (FacebookLeadsEndpoint).
#
# Records it hands back carry the finished message under 'stored' (see
# WhatsappInbox.message) and a cloud media id under 'mediaRef'.
class WhatsappCloudApi
  # A subclass of EvolutionApi::Error, so every `rescue EvolutionApi::Error`
  # around a gateway call covers official numbers too.
  class Error < EvolutionApi::Error
    attr_reader :code

    def initialize(message, code: nil)
      super(message)
      @code = code
    end
  end

  GRAPH = 'https://graph.facebook.com'
  # What Meta's error codes mean for the person sending.
  FRIENDLY = {
    131_047 => 'More than 24 hours have passed since this customer last messaged. Send an approved template to start the conversation again.',
    131_030 => 'This number is not on the test number\'s list of allowed recipients (Meta → WhatsApp → API Setup).',
    131_026 => 'WhatsApp could not deliver to this number (it may not be on WhatsApp, or has not accepted the latest terms).',
    131_056 => 'Too many messages to this customer in a short time. Wait a moment and try again.',
    131_048 => 'Meta is limiting this number\'s messages because of low quality. Try again later.',
    130_429 => 'Meta\'s rate limit was reached. Try again in a minute.',
    132_001 => 'That template does not exist in this language, or is not approved yet.',
    # Calling (WhatsappCall)
    138_000 => 'Calling is not turned on for this WhatsApp number on Meta.',
    138_001 => 'This customer cannot be called on WhatsApp (old app, or not on WhatsApp).',
    138_003 => 'There is already a call going on with this customer.',
    138_006 => 'This customer has not allowed calls yet. Ask for call permission first.',
    138_007 => 'The call could not connect in time. Try again.',
    138_009 => 'Call permission was already asked recently. WhatsApp allows 1 request a day and 2 a week.',
    138_012 => 'This number has made its 100 outgoing calls for today.',
    138_013 => 'Outgoing calls are not available for this WhatsApp number.',
    138_014 => 'Meta has paused calling on this number because of low quality.',
    138_015 => 'Calling needs a messaging limit of at least 2,000 a day on this number.',
    138_017 => 'This customer already allows calls; no need to ask again.',
    138_018 => 'Calling is not fully set up (the "calls" webhook field must be subscribed on Meta).',
    # Registering a number (Embedded Signup, WhatsappSignup)
    133_005 => 'The number already has a two-step verification PIN. Enter that PIN to finish (or reset it in WhatsApp Manager → Phone numbers → Two-step verification).',
    133_006 => 'The phone number has to be verified on Meta before it can be registered.',
    133_016 => 'Meta allows only a few registration attempts an hour. Try again later.',
    190 => 'The access token is not valid (wrong, expired or revoked). Generate a new one on Meta and save it under Settings → WhatsApp.'
  }.freeze

  # token: a token to call with instead of the number's own, and number may
  # then be nil (Embedded Signup, WhatsappSignup, before the number is saved).
  def initialize(number, token: nil)
    @number = number
    @token = token.presence || number&.access_token
    raise Error, 'This official WhatsApp number has no access token. Add it under Settings → WhatsApp.' if @token.blank?
  end

  # Called with the app's own credentials ("app_id|app_secret"), for the two
  # Embedded Signup calls that come before any business token.
  def self.as_app
    raise Error, 'META_APP_ID and META_APP_SECRET are not set on this server.' unless MetaGraph.configured?

    new(nil, token: "#{MetaGraph.app_id}|#{MetaGraph.app_secret}")
  end

  attr_reader :number

  def instance
    number.instance
  end

  def cloud?
    true
  end

  # ── Connection: nothing to pair ───────────────────────────────────────────
  def state
    'open'
  end

  def connected?
    true
  end

  def connect
    raise Error, 'An official number is connected on Meta, not with a QR code.'
  end

  def logout; end

  def delete_instance; end

  def webhook; end

  def set_webhook(**); end

  # Meta has no lookup for whether a number is on WhatsApp; a send to one
  # that is not fails with 131026 instead.
  def on_whatsapp?(_number); end

  def whatsapp_numbers(_numbers)
    {}
  end

  def lid_phones(_lids)
    {}
  end

  def contacts
    []
  end

  # An official number is in no groups, and Meta keeps no archive: the
  # dock's own archive (WhatsappArchivedChat) is all there is.
  def groups
    []
  end

  def archive_chat(_jid, archive: true); end

  # Labels belong to the WhatsApp Business app; the Cloud API has none.
  def labels
    []
  end

  def chat_labels(_jid)
    []
  end

  def set_label(_number, _label_id, add: true)
    raise Error, 'Labels are only on numbers linked by QR code (the WhatsApp Business app).'
  end

  # The number as Meta has it: { 'display_phone_number', 'verified_name',
  # 'quality_rating', 'id' }. Settings checks a new token with it.
  def profile
    get(number.phone_number_id, fields: 'display_phone_number,verified_name,quality_rating')
  end

  # ── Embedded Signup (WhatsappSignup) ───────────────────────────────────────

  # The one-time code from the signup popup → the business's token. As app.
  def exchange_code(code)
    token = get('oauth/access_token', client_id: MetaGraph.app_id, client_secret: MetaGraph.app_secret, code: code.to_s)['access_token']
    raise Error, 'Meta did not hand over an access token. Try connecting again.' if token.blank?

    token
  end

  # What Meta knows about a token: { 'is_valid', 'expires_at' (unix, 0 =
  # never), 'granular_scopes' => [{ 'scope', 'target_ids' }] }. As app.
  def token_info(token)
    get('debug_token', input_token: token)['data'] || {}
  end

  # The WhatsApp Business Accounts a token_info was granted.
  def self.granted_wabas(info)
    scopes = Array(info['granular_scopes']).select { |s| s['scope'].to_s.start_with?('whatsapp_business') }
    scopes.flat_map { |s| Array(s['target_ids']) }.map(&:to_s).uniq
  end

  # When a token_info's token runs out, or nil for never.
  def self.expires_at(info)
    at = info['expires_at'].to_i
    at.positive? ? Time.zone.at(at) : nil
  end

  # A new 60-day token in place of a 60-day system-user token that has not
  # expired yet (Meta: "refresh within 60 days"). The old one keeps working
  # until its own end. As app.
  def refresh_token(token)
    fresh = get('oauth/access_token', grant_type: 'fb_exchange_token', client_id: MetaGraph.app_id,
                                      client_secret: MetaGraph.app_secret, set_token_expires_in_60_days: true,
                                      fb_exchange_token: token)['access_token']
    raise Error, 'Meta did not hand over a renewed access token.' if fresh.blank?

    fresh
  end

  # The phone numbers in a WhatsApp Business Account: [{ 'id', 'display_phone_number', 'verified_name' }].
  def waba_phone_numbers(waba_id)
    Array(get("#{waba_id}/phone_numbers", fields: 'id,display_phone_number,verified_name')['data'])
  end

  # Sends the account's webhooks (messages, statuses, calls) to this app.
  def subscribe_app(waba_id)
    post_json("#{waba_id}/subscribed_apps", {})
  end

  # Puts the number on the Cloud API with a two-step verification PIN (a new
  # number gets it; one that already has a PIN must be given that one).
  def register(pin)
    post_json("#{number.phone_number_id}/register", messaging_product: 'whatsapp', pin: pin.to_s)
  end

  # ── Chat list and history: the app's own copy ────────────────────────────

  # The latest chats, newest first, shaped like Evolution's findChats rows
  # (WhatsappInbox.chats reads them). unreadCount: the customer's messages
  # since the business last wrote; the dock lowers it with WhatsappReadMarks.
  # skip: that many newest left out, for older pages.
  def chats(limit: 60, skip: 0)
    scope = WhatsappMessage.where(instance: instance)
    last_ids = scope.group(:remote_jid).maximum(:id).values
    rows = WhatsappMessage.where(id: last_ids).order(sent_at: :desc, id: :desc).offset(skip).limit(limit).to_a
    return [] if rows.empty?

    jids = rows.map(&:remote_jid)
    names = scope.where(remote_jid: jids, from_me: false).where.not(push_name: [nil, ''])
                 .group(:remote_jid).maximum(:push_name)
    unread = unread_counts(jids)
    rows.map do |row|
      {
        'remoteJid' => row.remote_jid, 'pushName' => names[row.remote_jid], 'unreadCount' => unread[row.remote_jid].to_i,
        'updatedAt' => row.sent_at.iso8601,
        'lastMessage' => {
          'key' => { 'id' => row.message_id, 'remoteJid' => row.remote_jid, 'fromMe' => row.from_me },
          'pushName' => row.push_name, 'messageTimestamp' => row.sent_at.to_i, 'status' => row.status,
          'message' => { 'conversation' => row.body.to_s }
        }
      }
    end
  end

  # One chat's messages, newest first, as records (see the class comment).
  def messages(remote_jid, page: 1, per: 40)
    WhatsappMessage.where(instance: instance, remote_jid: remote_jid)
                   .order(sent_at: :desc, id: :desc).offset((page.to_i - 1).clamp(0, 1000) * per).limit(per)
                   .map { |row| self.class.record(row) }
  end

  def self.record(row)
    {
      'key' => { 'id' => row.message_id, 'remoteJid' => row.remote_jid, 'fromMe' => row.from_me },
      'pushName' => row.push_name, 'messageTimestamp' => row.sent_at.to_i, 'mediaRef' => row.media_ref,
      'stored' => row.as_message.merge(author: nil)
    }
  end

  # ── Sending ──────────────────────────────────────────────────────────────

  # number: international digits or a chat's jid. quoted: as EvolutionApi's;
  # Meta needs only the replied-to message's id.
  def send_text(number:, text:, quoted: nil)
    to = digits(number)
    payload = { messaging_product: 'whatsapp', recipient_type: 'individual', to: to,
                type: 'text', text: { preview_url: false, body: text } }
    reply_to = quoted&.dig(:key, :id)
    payload[:context] = { message_id: reply_to } if reply_to.present?
    answer = post_json("#{self.number.phone_number_id}/messages", payload)
    sent_record(answer, to, text: text)
  end

  # mediatype: 'image', 'video' or 'document'. Uploaded to Meta first, then sent by id.
  # quoted: as #send_text's.
  def send_media(number:, data:, mimetype:, file_name:, caption: nil, mediatype: 'document', quoted: nil)
    to = digits(number)
    media_id = upload(data, mimetype, file_name)
    type = %w[image video].include?(mediatype.to_s) ? mediatype.to_s : 'document'
    payload = { id: media_id }
    payload[:caption] = caption if caption.present?
    payload[:filename] = file_name if type == 'document'
    message = { messaging_product: 'whatsapp', recipient_type: 'individual', to: to, type: type, type => payload }
    reply_to = quoted&.dig(:key, :id)
    message[:context] = { message_id: reply_to } if reply_to.present?
    answer = post_json("#{self.number.phone_number_id}/messages", message)
    text = case type
           when 'image' then ['📷', caption.presence || 'Photo'].join(' ')
           when 'video' then ['🎥', caption.presence || 'Video'].join(' ')
           else ['📄', file_name.presence || 'Document', caption.presence].compact.join(' ')
           end
    sent_record(answer, to, text: text, media: true, kind: type, file_name: (file_name if type == 'document'),
                            media_ref: media_id)
  end

  # A sticker (WhatsappSticker). Meta takes WebP only.
  def send_sticker(number:, data:, quoted: nil)
    unless data.byteslice(8, 4) == 'WEBP'
      raise Error, 'An official number can only send WebP stickers. Add this one again from Chrome or Edge.'
    end

    to = digits(number)
    media_id = upload(data, 'image/webp', 'sticker.webp')
    message = { messaging_product: 'whatsapp', recipient_type: 'individual', to: to, type: 'sticker', sticker: { id: media_id } }
    reply_to = quoted&.dig(:key, :id)
    message[:context] = { message_id: reply_to } if reply_to.present?
    answer = post_json("#{self.number.phone_number_id}/messages", message)
    sent_record(answer, to, text: 'Sticker', media: true, kind: 'sticker', media_ref: media_id)
  end

  # A voice note. Meta takes only Ogg Opus for voice, so the recording is
  # converted here first (WhatsappVoice, needs ffmpeg on the server).
  def send_voice(number:, data:, mimetype: nil)
    unless WhatsappVoice.available?
      raise Error, 'Voice messages from an official number need ffmpeg on the server. Ask a developer to install it.'
    end

    to = digits(number)
    audio, type = WhatsappVoice.prepare(data, mimetype)
    media_id = upload(audio, type, 'voice.ogg')
    answer = post_json("#{self.number.phone_number_id}/messages",
                       messaging_product: 'whatsapp', recipient_type: 'individual', to: to,
                       type: 'audio', audio: { id: media_id })
    sent_record(answer, to, text: '🎤 Voice message', media: true, kind: 'audio', media_ref: media_id)
  end

  def send_document(number:, pdf:, file_name:, caption: nil)
    send_media(number: number, data: pdf, mimetype: 'application/pdf', file_name: file_name, caption: caption)
  end

  # An approved template (WhatsApp Manager → Message templates), the only
  # thing that may start a conversation. body_params fill {{1}}, {{2}}, … in
  # order. preview: the text saved and shown for it (the filled-in body).
  def send_template(number:, name:, language:, body_params: [], preview: nil)
    to = digits(number)
    template = { name: name, language: { code: language } }
    params = Array(body_params).map { |value| { type: 'text', text: value.to_s } }
    template[:components] = [{ type: 'body', parameters: params }] if params.any?
    answer = post_json("#{self.number.phone_number_id}/messages",
                       messaging_product: 'whatsapp', recipient_type: 'individual', to: to,
                       type: 'template', template: template)
    sent_record(answer, to, text: preview.presence || "Template: #{name}")
  end

  # The account's approved templates: [{ name:, language:, category:, body:,
  # params: count of {{n}} in the body }].
  def templates
    message_templates.select { |t| t['status'] == 'APPROVED' }.map do |t|
      body = Array(t['components']).find { |c| c['type'] == 'BODY' }&.dig('text').to_s
      { name: t['name'], language: t['language'], category: t['category'], body: body,
        params: body.scan(/\{\{\s*(\d+)\s*\}\}/).flatten.map(&:to_i).max.to_i }
    end
  end

  # Every template of the number's WhatsApp Business Account, whatever its
  # status (APPROVED, PENDING, REJECTED, PAUSED, DISABLED), as Meta lists them.
  def message_templates
    rows = get("#{number.waba_id}/message_templates",
               fields: 'id,name,language,status,category,components,rejected_reason', limit: 200)
    Array(rows['data'])
  end

  # Sends a new template (WhatsappCloudTemplate) to Meta for review. Returns
  # { 'id', 'status', 'category' }; status is usually PENDING, sometimes
  # APPROVED at once.
  def create_template(template)
    post_json("#{number.waba_id}/message_templates",
              name: template.name, category: template.category, language: template.language,
              components: template.components)
  end

  # Deletes a template by name (every language of it).
  def delete_template(name)
    uri = graph_uri("#{number.waba_id}/message_templates", name: name.to_s)
    req = Net::HTTP::Delete.new(uri)
    authorize(req)
    fetch(uri, req)
  end

  # A received or sent message's photo / document: { 'base64', 'mimetype',
  # 'fileName' }, as EvolutionApi#media answers. Meta keeps media for 30 days.
  # stored: for EvolutionApi#media's albums; Meta finds every file by its id.
  def media(message_id, stored: nil)
    row = WhatsappMessage.find_by(instance: instance, message_id: message_id.to_s)
    raise Error, 'That file is no longer available on WhatsApp.' unless row&.media_ref

    info = get(row.media_ref)
    raise Error, 'That file is no longer available on WhatsApp.' if info['url'].blank?

    { 'base64' => Base64.strict_encode64(download(info['url'])), 'mimetype' => info['mime_type'].to_s,
      'fileName' => row.file_name }
  end

  # ── Calling (WhatsappCall) ───────────────────────────────────────────────
  # The browser makes and answers the SDP (WebRTC); these relay it to Meta.

  # Turns on WhatsApp voice calls for the number (the call button shows in
  # customers' chats). Meta wants a messaging limit of 2,000+ a day for it.
  def enable_calling
    post_json("#{number.phone_number_id}/settings", calling: { status: 'ENABLED', call_icon_visibility: 'DEFAULT' })
  end

  # action: 'pre_accept' / 'accept' (with the browser's SDP answer), 'reject'
  # or 'terminate' on call_id. Meta answers { success: true }.
  def call_action(call_id, action, sdp: nil)
    body = { messaging_product: 'whatsapp', call_id: call_id.to_s, action: action }
    body[:session] = { sdp_type: 'answer', sdp: sdp } if sdp.present?
    post_json("#{number.phone_number_id}/calls", body)
  end

  # Starts a call to a customer with the browser's SDP offer; returns Meta's
  # call id. Meta's answer to the offer comes later, on the calls webhook.
  def start_call(to:, sdp:)
    answer = post_json("#{number.phone_number_id}/calls",
                       messaging_product: 'whatsapp', to: digits(to), action: 'connect',
                       session: { sdp_type: 'offer', sdp: sdp })
    answer.dig('calls', 0, 'id').to_s.presence || raise(Error, 'Meta did not start the call.')
  end

  # Whether the customer allows this number to call them:
  # { status: 'temporary' | 'permanent' | 'no_permission', expires_at:,
  #   can_call:, can_request: }.
  def call_permission(to)
    answer = get("#{number.phone_number_id}/call_permissions", user_wa_id: digits(to))
    actions = Array(answer['actions']).to_h { |a| [a['action_name'], a['can_perform_action'] == true] }
    expires = answer.dig('permission', 'expiration_time') || answer.dig('permission', 'expiration')
    {
      status: answer.dig('permission', 'status').to_s.presence || 'no_permission',
      expires_at: (Time.zone.at(expires.to_i).iso8601 if expires.to_i.positive?),
      can_call: actions.fetch('start_call', false), can_request: actions.fetch('send_call_permission_request', false)
    }
  end

  # Asks the customer to allow calls (a WhatsApp "Allow calls" message). Only
  # inside the 24-hour window; 1 a day and 2 a week per customer.
  def request_call_permission(to:, text:)
    to = digits(to)
    answer = post_json("#{number.phone_number_id}/messages",
                       messaging_product: 'whatsapp', recipient_type: 'individual', to: to, type: 'interactive',
                       interactive: { type: 'call_permission_request', action: { name: 'call_permission_request' },
                                      body: { text: text } })
    sent_record(answer, to, text: "📞 #{text}")
  end

  # Blue ticks: marking the newest message read marks the ones before it too.
  def mark_read(keys)
    id = Array(keys).filter_map { |k| (k[:id] || k['id']).presence }.last
    return unless id

    post_json("#{number.phone_number_id}/messages", messaging_product: 'whatsapp', status: 'read', message_id: id)
  end

  private

  def digits(number_or_jid)
    to = number_or_jid.to_s.split('@').first.to_s.delete('^0-9')
    raise Error, 'Enter the number with its country code.' if to.length < 8

    to
  end

  def sent_record(answer, to, text:, media: false, kind: nil, file_name: nil, media_ref: nil)
    id = answer.dig('messages', 0, 'id').to_s
    wa_id = answer.dig('contacts', 0, 'wa_id').to_s.delete('^0-9').presence || to
    now = Time.current.to_i
    {
      'key' => { 'id' => id, 'remoteJid' => "#{wa_id}@s.whatsapp.net", 'fromMe' => true },
      'messageTimestamp' => now, 'mediaRef' => media_ref,
      'stored' => { id: id, from_me: true, author: nil, text: text.to_s, media: media, kind: kind, file_name: file_name,
                    thumb: nil, ts: now, at: Time.zone.at(now).iso8601, status: 'pending' }
    }
  end

  def upload(data, mimetype, file_name)
    uri = graph_uri("#{number.phone_number_id}/media")
    req = Net::HTTP::Post.new(uri)
    authorize(req)
    req.set_form([['messaging_product', 'whatsapp'], ['type', mimetype],
                  ['file', StringIO.new(data), { filename: file_name.presence || 'file', content_type: mimetype }]],
                 'multipart/form-data')
    id = fetch(uri, req, timeout: 120)['id'].to_s
    raise Error, 'Meta did not accept the file.' if id.blank?

    id
  end

  def get(path, **params)
    uri = graph_uri(path, params)
    req = Net::HTTP::Get.new(uri)
    authorize(req)
    fetch(uri, req)
  end

  def post_json(path, body)
    uri = graph_uri(path)
    req = Net::HTTP::Post.new(uri)
    authorize(req)
    req['Content-Type'] = 'application/json'
    req.body = body.to_json
    fetch(uri, req)
  end

  # Media URLs need the same bearer token, and are not JSON.
  def download(url)
    uri = URI(url)
    raise Error, 'WhatsApp gave an unexpected file address.' unless uri.is_a?(URI::HTTPS)

    req = Net::HTTP::Get.new(uri)
    authorize(req)
    status, body = perform(uri, req, 90)
    raise Error, "WhatsApp file download failed (HTTP #{status})." unless (200..299).cover?(status)

    body
  end

  # A Graph API URL, with appsecret_proof only when the app secret is known: a
  # token made for this app passes either way, and a wrong proof would fail
  # every call.
  def graph_uri(path, params = {})
    params = params.dup
    # (An app token, "id|secret", carries no proof.)
    if MetaGraph.app_secret.present? && !@token.include?('|')
      params[:appsecret_proof] = OpenSSL::HMAC.hexdigest('SHA256', MetaGraph.app_secret, @token)
    end
    uri = URI("#{GRAPH}/#{MetaGraph.version}/#{path}")
    uri.query = params.to_query if params.any?
    uri
  end

  def authorize(req)
    req['Authorization'] = "Bearer #{@token}"
  end

  # Meta's JSON answer, or Error with a message fit for the person sending.
  def fetch(uri, req, timeout: 30)
    status, raw = perform(uri, req, timeout)
    body = JSON.parse(raw.presence || '{}')
    if (err = body['error']).is_a?(Hash)
      code = err['code'].to_i
      detail = err['error_user_msg'].presence || err.dig('error_data', 'details').presence || err['message'].presence
      raise Error.new(FRIENDLY[code] || "WhatsApp error #{code}: #{detail || 'unknown'}", code: code)
    end
    raise Error.new("WhatsApp returned HTTP #{status}.", code: 0) unless (200..299).cover?(status)

    body
  rescue JSON::ParserError
    raise Error.new('WhatsApp returned an unreadable response.', code: 0)
  end

  # The one place that goes over the network: [HTTP status, body].
  def perform(uri, req, timeout)
    res = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 8, read_timeout: timeout) { |http| http.request(req) }
    [res.code.to_i, res.body.to_s]
  rescue Net::OpenTimeout, Net::ReadTimeout, SocketError, Errno::ECONNREFUSED, Errno::ECONNRESET, OpenSSL::SSL::SSLError => e
    raise Error.new("Could not reach WhatsApp (#{e.class.name.demodulize}).", code: 0)
  end

  # Customer messages since the business last wrote, per chat.
  def unread_counts(jids)
    sql = <<~SQL.squish
      SELECT m.remote_jid, COUNT(*) FROM whatsapp_messages m
      WHERE m.instance = ? AND m.from_me = FALSE AND m.remote_jid IN (?)
        AND m.sent_at > COALESCE((SELECT MAX(o.sent_at) FROM whatsapp_messages o
                                  WHERE o.instance = m.instance AND o.remote_jid = m.remote_jid AND o.from_me = TRUE),
                                 '1970-01-01')
      GROUP BY m.remote_jid
    SQL
    WhatsappMessage.connection.select_rows(WhatsappMessage.sanitize_sql_array([sql, instance, jids])).to_h
  end
end
