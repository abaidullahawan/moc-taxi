# frozen_string_literal: true

# WhatsApp voice calls on QR-linked (Evolution) numbers, free of charge,
# through the wa_voice service (wa_voice/ in this repository: Go, built on
# meowcaller). Evolution carries no voice, so each number that takes calls
# gets a second linked device there, linked from Settings → WhatsApp
# (WhatsappNumbersController#voice_link), and WhatsappNumber#voice? is true.
#
#   the app → wa_voice     link / status / unlink / end a call (#request)
#   wa_voice → the app     POST /wa-voice-events (WaVoiceEndpoint → WaVoiceEvents)
#   browser ↔ wa_voice     the call's audio, over a WebSocket opened with a
#                          #ticket the app signs for one user and one call
#
# Calls are kept like the official numbers' (WhatsappCall): the same
# every-page ringer, chat line and call log.
#
# Environment (Puma):
#   WA_VOICE_SECRET   shared with wa_voice; calling is off without it
#   WA_VOICE_URL      where the app reaches it (default http://127.0.0.1:3077)
#   WA_VOICE_WS_URL   where browsers reach it; default wss://<this host>/wa-voice/ws
#                     (nginx proxies it), or ws://127.0.0.1:3077/ws in development
module WaVoice
  class Error < StandardError; end

  HEADER = 'X-Wa-Voice-Signature'
  # A ticket is used within seconds of being made; the margin is for slow
  # microphone prompts.
  TICKET_TTL = 2.minutes

  module_function

  def secret
    ENV['WA_VOICE_SECRET'].to_s
  end

  def enabled?
    secret.length >= 32
  end

  def url
    (ENV['WA_VOICE_URL'].presence || 'http://127.0.0.1:3077').chomp('/')
  end

  # The browser's audio socket.
  def ws_url(request)
    return ENV['WA_VOICE_WS_URL'] if ENV['WA_VOICE_WS_URL'].present?
    return "#{url.sub(/\Ahttp/, 'ws')}/ws" unless Rails.env.production?

    "#{request.ssl? ? 'wss' : 'ws'}://#{request.host_with_port}/wa-voice/ws"
  end

  # Signed permission for one browser to open one call's audio:
  #   op 'answer'  take incoming call: on number (claimed in the app first)
  #   op 'dial'    call to: (digits) from number
  def ticket(op:, number:, user:, call: nil, to: nil, name: nil)
    body = { op: op, line: number.id, user: user.id, call: call, to: to, name: name&.first(80),
             # "Record calls" on Settings → WhatsApp (WhatsappSetting#call_recording):
             # wa_voice records only the calls whose ticket says so.
             rec: (true if WhatsappSetting.call_recording?(number.company)),
             exp: TICKET_TTL.from_now.to_i, nonce: SecureRandom.hex(12) }.compact
    payload = Base64.urlsafe_encode64(body.to_json, padding: false)
    "#{payload}.#{Base64.urlsafe_encode64(OpenSSL::HMAC.digest('SHA256', secret, payload), padding: false)}"
  end

  # What the browser needs to open the call's audio.
  def session(request, **ticket_args)
    { ws: ws_url(request), ticket: ticket(**ticket_args) }
  end

  def valid_signature?(body, signature)
    return false unless enabled? && signature.present?

    ActiveSupport::SecurityUtils.secure_compare(OpenSSL::HMAC.hexdigest('SHA256', secret, body.to_s), signature.to_s)
  end

  # { 'state' => unlinked|qr|connecting|connected|error, 'phone', 'qr' (a data:
  # URL), 'qr_expires_in', 'error' }
  def status(number)
    request(:get, "/lines/#{number.id}")
  end

  # Starts linking (the answer usually carries the QR already) or reconnects.
  def link(number)
    request(:post, "/lines/#{number.id}/link", timeout: 20)
  end

  # Logs the calling device out (it leaves the phone's Linked devices).
  def unlink(number)
    request(:delete, "/lines/#{number.id}", timeout: 20)
  end

  # how: 'reject' (a ringing call) or 'hangup'.
  def end_call(number, call_id, how)
    request(:post, "/lines/#{number.id}/calls/#{ERB::Util.url_encode(call_id)}/end?how=#{how == 'reject' ? 'reject' : 'hangup'}")
  end

  # A call's recording from wa_voice: [status, body, content_range]. range is
  # the browser's Range header, passed on so the player can seek.
  def recording(number, call_id, range: nil)
    raise Error, 'Calling is not set up on this server.' unless enabled?

    uri = URI("#{url}/lines/#{number.id}/recordings/#{ERB::Util.url_encode(call_id)}")
    http = Net::HTTP.new(uri.host, uri.port)
    http.use_ssl = uri.scheme == 'https'
    http.open_timeout = 3
    http.read_timeout = 30
    req = Net::HTTP::Get.new(uri)
    req['Authorization'] = "Bearer #{secret}"
    req['Range'] = range if range.to_s.match?(/\Abytes=\d*-\d*\z/)
    res = http.request(req)
    raise Error, 'The recording is no longer on the calling server.' if res.is_a?(Net::HTTPNotFound)
    raise Error, "The calling service answered #{res.code}." unless res.is_a?(Net::HTTPSuccess)

    [res.code.to_i, res.body.to_s, res['Content-Range']]
  rescue Errno::ECONNREFUSED, Errno::ECONNRESET, Errno::EHOSTUNREACH, Net::OpenTimeout, Net::ReadTimeout, SocketError, IOError
    raise Error, 'The calling service is not running. Ask your administrator to start wa_voice.'
  end

  def delete_recording(number, call_id)
    request(:delete, "/lines/#{number.id}/recordings/#{ERB::Util.url_encode(call_id)}")
  end

  def request(method, path, timeout: 8)
    raise Error, 'Calling is not set up on this server.' unless enabled?

    uri = URI("#{url}#{path}")
    http = Net::HTTP.new(uri.host, uri.port)
    http.use_ssl = uri.scheme == 'https'
    http.open_timeout = 3
    http.read_timeout = timeout
    req = { get: Net::HTTP::Get, post: Net::HTTP::Post, delete: Net::HTTP::Delete }.fetch(method).new(uri)
    req['Authorization'] = "Bearer #{secret}"
    req['Accept'] = 'application/json'
    res = http.request(req)
    data = begin
      JSON.parse(res.body.presence || '{}')
    rescue JSON::ParserError
      {}
    end
    raise Error, (data['error'].presence || "The calling service answered #{res.code}.") unless res.is_a?(Net::HTTPSuccess)

    data
  rescue Errno::ECONNREFUSED, Errno::ECONNRESET, Errno::EHOSTUNREACH, Net::OpenTimeout, Net::ReadTimeout, SocketError, IOError
    raise Error, 'The calling service is not running. Ask your administrator to start wa_voice.'
  end
end
