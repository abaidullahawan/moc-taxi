# frozen_string_literal: true

# Webhook side of "new WhatsApp numbers become leads" (WhatsappSetting
# lead_mode 'auto'). WhatsappEventsEndpoint hands it every Evolution body;
# for an incoming one-to-one message to a company that has it on, it queues
# WhatsappLeadJob, which checks the CRM and makes the lead on the tenant.
# Only for the company's numbers ticked under Settings → WhatsApp
# (WhatsappNumber#auto_leads, every number unless someone unticked it).
#
# Runs in the webhook, so it never touches a tenant database and never fails
# the request. A number is queued at most once a day per company (a Redis
# claim): a chatty customer does not queue a job per message, and the job
# itself never makes a second lead for a number that has one. The company's
# own people and numbers never become leads (WhatsappTeamPhones).
module WhatsappAutoLead
  # Messages older than this are history (Evolution replaying after a
  # reconnect), not a new contact.
  MAX_AGE = 1.day
  CLAIM_TTL = 1.day.to_i

  module_function

  def consider(instance, body)
    return unless body['event'].to_s == 'messages.upsert'

    raws = incoming(body['data'])
    return if raws.empty?

    number = WhatsappNumber.find_by(instance: instance)
    return unless number&.auto_leads? && WhatsappSetting.find_by(company: number.company)&.auto_leads?

    raws.each do |raw|
      phone = phone_of(number, raw)
      next unless phone && claim(number.company, phone)
      next if WhatsappTeamPhones.include?(number.company, phone)

      WhatsappLeadJob.perform_later(number.company, phone, raw['pushName'].to_s.first(100), number.id)
    end
  rescue StandardError => e
    Rails.logger.warn("[WhatsappAutoLead] #{instance}: #{e.class}: #{e.message}")
  end

  # The body's messages that someone else sent to the number: one-to-one,
  # recent, and a real message (not a delete, edit or reaction).
  def incoming(data)
    list = data.is_a?(Hash) && data.key?('messages') ? data['messages'] : data
    Array.wrap(list).select do |raw|
      next false unless raw.is_a?(Hash) && raw['key'].is_a?(Hash)

      key = raw['key']
      jid = key['remoteJid'].to_s
      key['fromMe'] != true && jid.match?(WhatsappMessage::KEPT_JID) && jid != WhatsappInbox::OFFICIAL_JID &&
        raw['messageTimestamp'].to_i > MAX_AGE.ago.to_i && WhatsappInbox.message(raw).present?
    end
  end

  # The sender's phone: their jid, its alternative address, or for a private
  # LID the phone the chat dock has learnt for it. nil when unknown.
  def phone_of(number, raw)
    key = raw['key']
    jid = key['remoteJid'].to_s
    phone = WhatsappInbox.phone_of(jid) || WhatsappInbox.phone_of(key['remoteJidAlt'].to_s)
    phone ||= WhatsappCache.store.read("whatsapp-lid/#{number.instance}/#{jid}").presence if jid.end_with?('@lid')
    phone if phone.to_s.length >= 10
  end

  def claim(company, phone)
    Sidekiq.redis { |r| r.set("moc:whatsapp:auto_lead:#{company}:#{phone}", 1, nx: true, ex: CLAIM_TTL) }
  end
end
