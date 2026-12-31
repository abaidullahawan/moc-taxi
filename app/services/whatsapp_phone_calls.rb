# frozen_string_literal: true

# Calls that happen on a QR-linked number's phone, for the dock's Calls tab,
# the chat and the CRM's call log: what the phone itself would list. Evolution's
# CALL webhook event brings two things.
#
# As it rings, Baileys' own word on an incoming call:
#   { id:, from:, date:, status:, isVideo:, isGroup:, groupJid: }
#   offer → ringing;  accept → taken on the phone;  reject → declined there;
#   timeout, terminate → missed
# It does not hear of calls made on the phone, nor how long any call lasted,
# and on some accounts WhatsApp no longer sends offers at all.
#
# So the word that counts is the phone's call log, which it shares with its
# linked devices when a call ends, and with past calls when it is linked. The
# gateway add-on (doc/evolution/phone-contacts.cjs) passes that on as
# { status: 'moc', kind: 'calls', records: }. It adds the calls nobody told of
# and puts the others right (.settle). Without the add-on only the first part
# works.
#
# A number with "Turn on calls" (WaVoice) hears its calls ring from wa_voice,
# so there only the call log is used, for what wa_voice did not carry.
module WhatsappPhoneCalls
  EVENT = 'call'
  # A call older than this when the phone tells of it is history: listed, but
  # it makes no line in the chat and no entry in the CRM's call log.
  RECENT = 1.day
  # WhatsApp's CallLogRecord.CallResult => what the call ended as. What is not
  # here (upcoming, ongoing, invalid) is no finished call.
  RESULTS = {
    0 => 'ended',    # connected
    1 => 'rejected',
    2 => 'missed',   # cancelled by the caller
    3 => 'ended',    # accepted on another device
    4 => 'missed',
    6 => 'missed',   # unavailable
    8 => 'failed',
    9 => 'missed'    # abandoned
  }.freeze

  module_function

  # From WhatsappEventsEndpoint, for every webhook body.
  def process(instance, body)
    data = body['data']
    return unless body['event'].to_s == EVENT && data.is_a?(Hash)

    number = WhatsappNumber.find_by(instance: instance)
    return if number.nil? || number.cloud?

    if data['status'] == 'moc' then told(number, data)
    elsif !number.voice? then ringing(number, data)
    end
  rescue StandardError => e
    Rails.logger.warn("[WhatsappPhoneCalls] #{instance}: #{e.class}: #{e.message}")
  end

  # ── the gateway add-on ──
  def told(number, data)
    case data['kind']
    when 'calls'
      changed = Array(data['records']).grep(Hash).map { |record| from_log(number, record) }
      news(number) if changed.any?
    when 'elsewhere' then elsewhere(number, data)
    end
  end

  # One entry of the phone's call log. Returns whether it told anything new.
  def from_log(number, record)
    status = RESULTS[record['result'].to_i]
    at = record['at'].to_i
    return false unless status && record['id'].present? && at.positive?

    found = {
      status: status, duration: (record['duration'].to_i if status == 'ended' && record['duration'].to_i.positive?),
      video: record['video'] == true, remote_jid: jid_in(record['jid']), phone: digits(record['phone'])
    }
    found[:phone] ||= WhatsappCall.phone_for(number.instance, found[:remote_jid])
    call = WhatsappCall.find_by(call_id: record['id'].to_s, instance: number.instance)
    return settle(call, found) if call

    add(number, record['id'].to_s, record['from_me'] == true, Time.zone.at(at), found)
  end

  def add(number, id, from_me, at, found)
    ended = at + found[:duration].to_i
    call = WhatsappCall.create!(
      **found, company: number.company, instance: number.instance, whatsapp_number_id: number.id, call_id: id,
               direction: from_me ? 'outbound' : 'inbound', created_at: at, ended_at: ended,
               push_name: name_for(number, found[:phone]), answered_at: (at if found[:status] == 'ended'),
               error: (WhatsappCall::ANSWERED_ON_PHONE if found[:status] == 'ended' && !from_me)
    )
    call.log if at > RECENT.ago
    true
  rescue ActiveRecord::RecordNotUnique
    false # told twice at the same moment
  end

  # A call already here, put right by the phone's call log. A call an agent
  # talked on in the CRM stays theirs; the rest is as the phone says.
  def settle(call, found)
    ours = call.answered_by_user_id || call.started_by_user_id
    was_open = call.open?
    # Settled already: talked on, declined in the CRM, or an agent's own call.
    talked = call.status == 'ended'
    kept = found[:status] != 'ended' && !was_open && (ours || call.status == 'rejected')
    call.duration = found[:duration] if call.duration.to_i.zero? && found[:duration]
    call.video = true if found[:video]
    call.phone ||= found[:phone]
    call.remote_jid ||= found[:remote_jid]
    unless talked || kept
      call.status = found[:status]
      call.error = (WhatsappCall::ANSWERED_ON_PHONE if found[:status] == 'ended' && call.inbound? && !ours)
    end
    call.ended_at ||= Time.current unless call.open?
    return false unless call.changed?

    call.save!
    call.broadcast('ended') if was_open
    call.log(again: !was_open) if call.created_at > RECENT.ago
    true
  end

  # Taken, or declined, on the phone or another of its linked devices.
  def elsewhere(number, data)
    call = WhatsappCall.find_by(call_id: data['id'].to_s, instance: number.instance)
    return unless call&.inbound? && call.answered_by_user_id.nil?

    status = data['reason'].to_s.start_with?('reject') ? 'rejected' : 'ended'
    news(number) if settle(call, { status: status })
  end

  # ── as it rings ──
  def ringing(number, data)
    id = data['id'].to_s
    return if id.blank?

    if data['status'] == 'offer'
      offered(number, id, data)
    else
      call = WhatsappCall.find_by(call_id: id, instance: number.instance)
      return unless call&.open?

      case data['status']
      when 'accept' then call.finish!(final: 'ended', error: WhatsappCall::ANSWERED_ON_PHONE)
      when 'reject' then call.finish!(final: 'rejected')
      when 'timeout', 'terminate' then call.finish!(final: 'missed')
      else return
      end
    end
    news(number)
  end

  def offered(number, id, data)
    group = jid_in(data['groupJid']) if data['isGroup'] == true
    jid = group || jid_in(data['from']) || jid_in(data['chatId'])
    phone = WhatsappCall.phone_for(number.instance, jid)
    WhatsappCall.create!(
      company: number.company, instance: number.instance, whatsapp_number_id: number.id, call_id: id,
      direction: 'inbound', status: 'ringing', video: data['isVideo'] == true, remote_jid: jid,
      phone: phone, push_name: name_for(number, phone), created_at: time_of(data['date'])
    )
  rescue ActiveRecord::RecordNotUnique
    nil # told twice, or the call log came first
  end

  # Who it is, for the call log: the contact saved in the CRM, else the phone's.
  def name_for(number, phone)
    return if phone.blank?

    WhatsappContact.names_for(number.company, [phone]).values.first ||
      WhatsappPhonebook.names(number.instance)["#{phone}@s.whatsapp.net"]
  end

  # The docks load their Calls tab again.
  def news(number)
    WhatsappLive.announce(number.instance, type: 'calls')
  end

  def time_of(date)
    [Time.zone.parse(date.to_s) || Time.current, Time.current].min
  rescue ArgumentError
    Time.current
  end

  def jid_in(jid)
    bare = jid.to_s.sub(/:\d+@/, '@')
    bare if bare.match?(WhatsappInbox::JID)
  end

  def digits(phone)
    phone.to_s[/\A\d{6,15}\z/]
  end
end
