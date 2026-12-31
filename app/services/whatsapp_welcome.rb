# frozen_string_literal: true

# The WhatsApp welcome message (WhatsappSetting#welcome?): when someone sends
# their first message to one of a company's numbers, that number replies on
# its own with the text the company wrote on Settings → WhatsApp.
#
# WhatsappEventsEndpoint hands it every Evolution body (.consider); for a
# fresh incoming one-to-one message to a company with the welcome on, from a
# chat with no earlier messages, it queues WhatsappWelcomeJob, which checks
# again (.first_contact?) and sends.
#
# "First message" means the chat has nothing before it: no message from
# either side in the app's copy (WhatsappMessage) or the gateway's own store,
# older than the burst the new message belongs to. So someone the company
# wrote to first (a PDF, a chat from the dock) is never welcomed, and a
# customer sending three messages in a row gets one welcome, not three. The
# company's own people and numbers are not welcomed (WhatsappTeamPhones).
#
# The webhook part never touches a tenant database and never fails the
# request.
module WhatsappWelcome
  # Messages older than this are history (Evolution replaying after a
  # reconnect, or a backlog): too late for a welcome.
  FRESH = 10.minutes
  # Messages this close before the new one are the same first contact
  # ("Hi" / "Price?" / "Is this available?"), not earlier history.
  BURST = 2.minutes
  # One job per chat per day at most, whatever the message count. The job's
  # history check is what stops a second welcome for good: the first one is
  # itself a message in the chat.
  CLAIM_TTL = 1.day.to_i

  module_function

  def consider(instance, body)
    return unless body['event'].to_s == 'messages.upsert'

    raws = WhatsappAutoLead.incoming(body['data']).select { |raw| raw['messageTimestamp'].to_i > FRESH.ago.to_i }
    return if raws.empty?

    number = WhatsappNumber.find_by(instance: instance)
    return unless number && WhatsappSetting.find_by(company: number.company)&.welcome?

    raws.uniq { |raw| raw['key']['remoteJid'] }.each do |raw|
      jid = raw['key']['remoteJid'].to_s
      ts = raw['messageTimestamp'].to_i
      # Cheap and indexed; the job asks the gateway too.
      next if earlier_saved?(number, jid, nil, raw['key']['id'], ts)
      next unless claim(instance, jid)

      phone = WhatsappAutoLead.phone_of(number, raw)
      next if phone && WhatsappTeamPhones.include?(number.company, phone)

      WhatsappWelcomeJob.perform_later(instance, jid, raw['key']['id'].to_s, ts)
    end
  rescue StandardError => e
    Rails.logger.warn("[WhatsappWelcome] #{instance}: #{e.class}: #{e.message}")
  end

  # True when the chat with jid had no message before the one (message_id,
  # sent at ts) that is to be welcomed. gateway: the number's EvolutionApi,
  # to look in its store too; a gateway that cannot answer leaves the app's
  # copy to decide.
  def first_contact?(number, jid, message_id, ts, gateway: nil)
    phone = WhatsappInbox.phone_of(jid)
    return false if earlier_saved?(number, jid, phone, message_id, ts)
    return true unless gateway

    cutoff = ts - BURST.to_i
    gateway.messages(jid, page: 1, per: 20).none? do |raw|
      key = raw['key'].is_a?(Hash) ? raw['key'] : {}
      next false if key['id'].to_s == message_id.to_s

      key['fromMe'] == true || raw['messageTimestamp'].to_i < cutoff
    end
  rescue EvolutionApi::Error => e
    Rails.logger.warn("[WhatsappWelcome] #{number.instance}: history not checked on the gateway: #{e.message}")
    true
  end

  # Any saved message in the chat other than this one that is ours (we wrote
  # to them, or already welcomed them) or older than the burst.
  def earlier_saved?(number, jid, phone, message_id, ts)
    chat = WhatsappMessage.where(instance: number.instance, remote_jid: jid)
    chat = chat.or(WhatsappMessage.where(instance: number.instance, company: number.company, phone: phone)) if phone
    chat.where.not(message_id: message_id.to_s)
        .where('from_me = TRUE OR sent_at < ?', Time.zone.at(ts - BURST.to_i))
        .exists?
  end

  def claim(instance, jid)
    Sidekiq.redis { |r| r.set("moc:whatsapp:welcome:#{instance}:#{jid}", 1, nx: true, ex: CLAIM_TTL) }
  end
end
