# frozen_string_literal: true

# What the wa_voice service reports (WaVoice), turned into the app's records.
# Its "line" is the WhatsappNumber's id.
#
#   linked / logged_out   the number's calling link (voice_linked_at)
#   incoming              a customer is calling: a ringing WhatsappCall, rung
#                         on every page (layouts/shared/_whatsapp_call_ringer)
#   outgoing              a call placed from the app (its user in "user")
#   ringing / answered    the call moved on
#   ended                 "reason" from WhatsApp, "duration" in seconds; the
#                         chat line and the call log follow (WhatsappCall#finish!)
#   recorded              the call's recording is saved on wa_voice ("format"
#                         m4a or wav, "size" in bytes); only made while the
#                         company has "Record calls" on (WaVoice#ticket)
#
# Calls are found by WhatsApp's call id and the number's instance, so a line
# can only touch its own number's calls.
module WaVoiceEvents
  module_function

  def process(data)
    number = WhatsappNumber.find_by(id: data['line'].to_i)
    return if number.nil? || number.cloud?

    case data['event']
    when 'linked'
      number.update!(voice_linked_at: Time.current, voice_phone: digits(data['phone']))
    when 'logged_out'
      number.update!(voice_linked_at: nil)
    when 'incoming' then incoming(number, data)
    when 'outgoing' then outgoing(number, data)
    else
      call = data['call_id'].present? && WhatsappCall.find_by(call_id: data['call_id'].to_s, instance: number.instance)
      on_call(call, data) if call
    end
  end

  def incoming(number, data)
    phone = digits(data['phone'])
    call = WhatsappCall.create!(
      company: number.company, instance: number.instance, whatsapp_number_id: number.id,
      call_id: data['call_id'].to_s, direction: 'inbound', status: 'ringing',
      phone: phone, push_name: (WhatsappContact.names_for(number.company, [phone]).values.first if phone)
    )
    call.broadcast('incoming')
  rescue ActiveRecord::RecordNotUnique
    nil # reported twice
  end

  def outgoing(number, data)
    call = WhatsappCall.create!(
      company: number.company, instance: number.instance, whatsapp_number_id: number.id,
      call_id: data['call_id'].to_s, direction: 'outbound', status: 'calling',
      phone: digits(data['phone']), push_name: data['name'].to_s.squish.first(255).presence,
      started_by_user_id: data['user'].presence&.to_i
    )
    call.broadcast('outgoing')
  rescue ActiveRecord::RecordNotUnique
    nil
  end

  def on_call(call, data)
    case data['event']
    when 'ringing'
      call.broadcast('ringing') if call.status == 'calling' && call.move_to!('ringing')
    when 'answered'
      attrs = { answered_at: Time.current }
      attrs[:answered_by_user_id] = data['user'].to_i if call.inbound? && call.answered_by_user_id.nil? && data['user'].present?
      call.broadcast('answered') if call.status != 'answered' && call.move_to!('answered', **attrs)
    when 'ended'
      call.finish!(duration: data['duration'].to_i.positive? ? data['duration'].to_i : nil, **outcome(call, data['reason'].to_s))
    when 'recorded'
      format = data['format'].to_s
      return unless WhatsappCall::RECORDING_FORMATS.include?(format) && call.has_attribute?(:recording_format)

      call.update!(recording_format: format, recording_size: data['size'].to_i)
    end
  end

  # How WhatsApp's end reason reads in the call's record.
  def outcome(call, reason)
    case reason
    when 'rejected'
      call.inbound? ? {} : { final: 'rejected' }
    when 'media_lost' then { failed: true, error: 'The call’s audio connection was lost.' }
    when 'offer_failed' then { failed: true, error: 'WhatsApp did not accept the call.' }
    when /\Aserver:/ then { failed: true, error: "WhatsApp refused the call (#{reason.delete_prefix('server:')})." }
    # Picked up on the phone itself (or another linked device).
    when /elsewhere/ then call.inbound? ? { final: 'ended', error: WhatsappCall::ANSWERED_ON_PHONE } : {}
    else {}
    end
  end

  def digits(phone)
    phone.to_s.gsub(/\D/, '').first(20).presence
  end
end
