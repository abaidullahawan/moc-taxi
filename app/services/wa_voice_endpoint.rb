# frozen_string_literal: true

# POST /wa-voice-events: where the wa_voice service reports calls and links
# (WaVoice, WaVoiceEvents).
#
# A bare Rack endpoint, like WhatsappEventsEndpoint: no login, no tenant
# database switch, no parameter logging. The body must carry the
# X-Wa-Voice-Signature that only wa_voice can make (HMAC with WA_VOICE_SECRET).
class WaVoiceEndpoint
  MAX_BODY = 64.kilobytes

  def self.call(env)
    request = ActionDispatch::Request.new(env)
    return reply(413) if request.content_length.to_i > MAX_BODY

    body = request.raw_post.to_s
    return reply(401) unless WaVoice.valid_signature?(body, request.headers[WaVoice::HEADER])

    data = JSON.parse(body)
    return reply(400) unless data.is_a?(Hash)

    WaVoiceEvents.process(data)
    reply(204)
  rescue JSON::ParserError
    reply(400)
  end

  def self.reply(status)
    [status, { 'Content-Type' => 'text/plain' }, []]
  end
end
