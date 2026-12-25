# frozen_string_literal: true

# "Also save it on the phone" in the chat dock's Save contact: writes a
# contact into the address book of the phone a WhatsApp number is linked on,
# as WhatsApp Web's "Sync contact to phone" does. Evolution API has no
# endpoint for it; the gateway's add-on doc/evolution/phone-contacts.cjs
# provides one (see doc/whatsapp_evolution_api.md, "Saving contacts to the
# phone").
#
# EVOLUTION_CONTACTS_URL: where that add-on listens, e.g.
# http://127.0.0.1:8091; unset, saving to the phone is not offered. Its key
# is Evolution's own (EVOLUTION_API_KEY). QR-linked numbers only: an official
# (Cloud API) number has no phone.
#
# At most PER_HOUR a number an hour: contacts are saved one click at a time,
# and a burst of address-book changes is what an automated account looks like.
module WhatsappPhoneContacts
  class Error < StandardError; end

  PER_HOUR = 30
  TIMEOUT = 30

  module_function

  def enabled?
    ENV['EVOLUTION_CONTACTS_URL'].present? && ENV['EVOLUTION_API_KEY'].present?
  end

  def available?(number)
    enabled? && number.present? && !number.cloud?
  end

  # Saves phone (international digits) as name in number's phone. Raises
  # Error, in words for the user, when it could not.
  def save!(number, phone:, name:)
    raise Error, 'Saving to the phone is not set up on this server.' unless available?(number)

    owner = owner_phone(number)
    raise Error, "“#{number.label}” is not linked to a phone right now." if owner.blank?

    throttle!(number)
    response = HTTParty.post("#{ENV['EVOLUTION_CONTACTS_URL'].chomp('/')}/phone-contacts",
                             headers: { 'apikey' => ENV['EVOLUTION_API_KEY'], 'Content-Type' => 'application/json' },
                             body: { owner: owner, jid: "#{phone}@s.whatsapp.net", fullName: name,
                                     firstName: name.to_s.split.first }.to_json,
                             timeout: TIMEOUT)
    return true if response.success?

    raise Error, error_text(response, number)
  rescue Errno::ECONNREFUSED, Errno::EHOSTUNREACH, SocketError, Net::OpenTimeout, Net::ReadTimeout => e
    Rails.logger.warn("[WhatsappPhoneContacts] #{number&.instance}: #{e.class}")
    raise Error, 'The WhatsApp gateway could not save it to the phone just now. Try again in a minute.'
  end

  def error_text(response, number)
    detail = response.parsed_response.is_a?(Hash) ? response.parsed_response['error'].to_s : ''
    Rails.logger.warn("[WhatsappPhoneContacts] #{number.instance}: #{response.code} #{detail.first(200)}")
    case response.code
    when 409 then "The phone of “#{number.label}” is not connected to WhatsApp right now."
    when 401, 404, 501 then 'Saving to the phone is not set up correctly on the WhatsApp gateway.'
    else 'WhatsApp did not save it to the phone. Try again in a minute.'
    end
  end

  # The number the phone is linked as: kept on the number, else as the
  # gateway lists it.
  def owner_phone(number)
    number.phone.presence || EvolutionApi.cached_instances[number.instance]&.dig(:phone)
  rescue EvolutionApi::Error
    nil
  end

  def throttle!(number)
    key = "moc:whatsapp:phone-contacts:#{number.instance}:#{Time.current.utc.strftime('%Y%m%d%H')}"
    count = Sidekiq.redis do |r|
      n = r.incr(key)
      r.expire(key, 2.hours.to_i) if n == 1
      n
    end
    return if count.to_i <= PER_HOUR

    raise Error, "At most #{PER_HOUR} contacts an hour are saved to the phone of “#{number.label}”. " \
                 'It is saved in the CRM; save it to the phone again later.'
  rescue RedisClient::Error
    nil
  end
end
