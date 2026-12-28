# frozen_string_literal: true

# "Get older messages from the phone" in the chat dock: asks the phone a
# number is linked on for the messages of one chat from before those the
# gateway has, as WhatsApp Web does. WhatsApp hands a linked device only its
# latest months when it is paired, so without this a chat stops there.
#
# Evolution API has no endpoint for it; the gateway's add-on
# doc/evolution/phone-contacts.cjs provides one (EVOLUTION_CONTACTS_URL, as
# WhatsappPhoneContacts). The phone answers in its own time, or not at all
# while it is off, so asking and looking for the answer are two short calls
# (.ask!, .answer): production's only web worker must never wait on a phone.
# Evolution stores what arrives itself, and findMessages then returns it.
#
# At most PER_HOUR requests a number an hour, so nobody's scrolling turns
# into a flood of requests to one phone.
module WhatsappPhoneHistory
  class Error < StandardError; end

  COUNT = 50 # messages a request, as WhatsApp Web
  PER_HOUR = 200
  TIMEOUT = 10
  REQUEST_ID = /\A[\w-]{4,100}\z/

  UNREACHABLE = [Errno::ECONNREFUSED, Errno::EHOSTUNREACH, Errno::ECONNRESET, SocketError, Net::OpenTimeout, Net::ReadTimeout].freeze

  module_function

  # QR-linked numbers only: an official (Cloud API) number has no phone.
  def available?(number)
    WhatsappPhoneContacts.available?(number)
  end

  # Asks for the COUNT messages before message, a findMessages record: the
  # oldest one the gateway has of the chat. Returns the request's id for
  # .answer. Raises Error, in words for the user, when it could not ask.
  # alt: the chat's other address (a LID and a phone for one person), which
  # the add-on tries when the phone sends nothing under the message's own.
  def ask!(number, message, alt: nil)
    owner = owner!(number)
    throttle!(number)
    key = message['key'].slice('remoteJid', 'id').merge('fromMe' => message.dig('key', 'fromMe') == true)
    response = HTTParty.post(url, headers: headers, timeout: TIMEOUT,
                                  body: { owner: owner, key: key, timestamp: message['messageTimestamp'].to_i,
                                          count: COUNT, alt: alt }.compact.to_json)
    request = response.parsed_response['request'].to_s if response.success? && response.parsed_response.is_a?(Hash)
    return request if request.present?

    raise Error, error_text(response, number)
  rescue *UNREACHABLE => e
    unreachable!(number, e)
  end

  # What became of a request: { state: 'waiting' }, or { state: 'arrived',
  # messages: how many, more: false when the phone says it has none left }.
  # { state: 'lost' } when the gateway no longer knows it (it was restarted).
  def answer(number, request)
    return { state: 'lost' } unless request.to_s.match?(REQUEST_ID)

    response = HTTParty.get(url, headers: headers, timeout: TIMEOUT, query: { owner: owner!(number), request: request })
    return { state: 'lost' } if response.code == 404
    raise Error, error_text(response, number) unless response.success? && response.parsed_response.is_a?(Hash)

    body = response.parsed_response
    return { state: 'waiting' } unless body['state'] == 'arrived'

    { state: 'arrived', messages: body['messages'].to_i, more: body['more'] != false }
  rescue *UNREACHABLE => e
    unreachable!(number, e)
  end

  def url
    "#{ENV['EVOLUTION_CONTACTS_URL'].chomp('/')}/chat-history"
  end

  def headers
    { 'apikey' => ENV['EVOLUTION_API_KEY'], 'Content-Type' => 'application/json' }
  end

  def owner!(number)
    raise Error, 'Older messages cannot be asked from the phone on this server.' unless available?(number)

    WhatsappPhoneContacts.owner_phone(number).presence ||
      raise(Error, "“#{number.label}” is not linked to a phone right now.")
  end

  def error_text(response, number)
    detail = response.parsed_response.is_a?(Hash) ? response.parsed_response['error'].to_s : ''
    Rails.logger.warn("[WhatsappPhoneHistory] #{number.instance}: #{response.code} #{detail.first(200)}")
    case response.code
    when 409 then "The phone of “#{number.label}” is not connected to WhatsApp right now."
    when 401, 404, 501 then 'The WhatsApp gateway needs its add-on updated before it can fetch older messages.'
    else 'WhatsApp did not take the request. Try again in a minute.'
    end
  end

  def unreachable!(number, error)
    Rails.logger.warn("[WhatsappPhoneHistory] #{number&.instance}: #{error.class}")
    raise Error, 'The WhatsApp gateway did not answer. Try again in a minute.'
  end

  def throttle!(number)
    key = "moc:whatsapp:phone-history:#{number.instance}:#{Time.current.utc.strftime('%Y%m%d%H')}"
    count = Sidekiq.redis do |r|
      n = r.incr(key)
      r.expire(key, 2.hours.to_i) if n == 1
      n
    end
    return if count.to_i <= PER_HOUR

    raise Error, "Older messages were asked from the phone of “#{number.label}” too often this hour. Try again later."
  rescue RedisClient::Error
    nil
  end
end
