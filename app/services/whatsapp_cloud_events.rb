# frozen_string_literal: true

# WhatsApp Cloud API webhooks (object "whatsapp_business_account"), which Meta
# posts to the app's one Meta webhook URL (FacebookLeadsEndpoint, already
# signature-checked there).
#
# Each change names the official number by metadata.phone_number_id; one that
# is not an official number of a company with the Cloud API pilot on
# (WhatsappSetting#cloud_api_enabled) is ignored. The rest is reshaped into
# the Evolution events the app already handles and run through
# WhatsappEventsEndpoint.process, so an official number's messages are saved
# (WhatsappMessage), reach open docks live (WhatsappLive), make leads
# (WhatsappAutoLead) and get the welcome message (WhatsappWelcome) the same
# way a QR-linked number's do.
#
#   field "messages", value.messages  incoming messages → messages.upsert
#   field "messages", value.statuses  sent / delivered / read ticks → messages.update;
#                                     "failed" is logged with Meta's reason; type
#                                     "call" ones (RINGING / ACCEPTED / REJECTED)
#                                     move an outgoing call along (WhatsappCall)
#   field "calls"                     voice calls (WhatsappCall): "connect" with an
#                                     SDP offer rings the docks; "connect" with an
#                                     answer completes an outgoing call; "terminate"
#                                     ends one. An outgoing call's progress comes
#                                     here too, as value.statuses of type "call"
#                                     (RINGING / ACCEPTED / REJECTED)
#
# Content (texts, SDPs) is never logged.
module WhatsappCloudEvents
  OBJECT = 'whatsapp_business_account'
  TICKS = { 'sent' => 'SERVER_ACK', 'delivered' => 'DELIVERY_ACK', 'read' => 'READ' }.freeze
  # Not conversation content: reactions (as with Evolution), the "user opened
  # the chat" ping, and number-change notices.
  SKIPPED = %w[reaction request_welcome system].freeze

  module_function

  # body: Meta's whole webhook JSON. Returns how many events were handled.
  def capture(body)
    return 0 unless body['object'] == OBJECT

    Array(body['entry']).sum do |entry|
      Array(entry['changes']).sum { |change| change_events(change) }
    end
  end

  def change_events(change)
    value = change['value'].is_a?(Hash) ? change['value'] : {}
    number = WhatsappNumber.cloud_for(value.dig('metadata', 'phone_number_id'))
    return 0 unless number && WhatsappSetting.cloud_api?(number.company)

    case change['field']
    when 'messages' then messages(number, value) + statuses(number, value)
    when 'calls' then calls(number, value) + call_statuses(number, value)
    else 0
    end
  end

  # ── Voice calls ──────────────────────────────────────────────────────────

  def calls(number, value)
    names = Array(value['contacts']).to_h { |c| [c['wa_id'].to_s.delete('^0-9'), c.dig('profile', 'name').to_s] }
    Array(value['calls']).sum do |call|
      next 0 unless call.is_a?(Hash) && call['id'].present?

      Rails.logger.info("[WhatsappCloud] #{number.instance} call #{call['id']} #{call['event']} #{call['direction']}")
      case call['event']
      when 'connect'
        if call.dig('session', 'sdp_type') == 'answer' || call['direction'] == 'BUSINESS_INITIATED'
          call_answer(number, call)
        else
          incoming_call(number, call, names, value)
        end
      when 'terminate' then call_ended(number, call)
      else 0
      end
    end
  end

  # A customer calling: saved with their offer, and rung on every dock.
  def incoming_call(number, call, names, value)
    sdp = call.dig('session', 'sdp').to_s
    return 0 if sdp.blank?

    phone = customer_phone(number, call, value)
    record = WhatsappCall.create_or_find_by!(call_id: call['id'].to_s, instance: number.instance) do |r|
      r.assign_attributes(company: number.company, instance: number.instance, whatsapp_number_id: number.id,
                          direction: 'inbound', phone: phone, push_name: names[phone].presence,
                          status: 'ringing', offer_sdp: sdp)
    end
    record.broadcast('incoming') if record.previously_new_record?
    1
  end

  # Meta's SDP answer to a call the app started: to the browser that made it.
  def call_answer(number, call)
    record = WhatsappCall.find_by(call_id: call['id'].to_s, instance: number.instance)
    sdp = call.dig('session', 'sdp').presence || call.dig('connection', 'webrtc', 'sdp')
    return 0 unless record && sdp.present?

    record.broadcast('answer_sdp', sdp: sdp)
    1
  end

  def call_ended(number, call)
    record = WhatsappCall.find_by(call_id: call['id'].to_s, instance: number.instance)
    return 0 unless record

    error = Array(call['errors']).first
    status = Array(call['status']).first.to_s.upcase
    record.finish!(duration: (call['duration'].to_i if call.key?('duration')),
                   error: (error && "#{error['code']} #{error['message'] || error['title']}".strip),
                   failed: status == 'FAILED')
    1
  end

  # The statuses of a "calls" change: an outgoing call's progress.
  def call_statuses(number, value)
    Array(value['statuses']).count do |s|
      next false unless s.is_a?(Hash) && s['type'] == 'call'

      call_status(number, s)
      true
    end
  end

  # An outgoing call's progress (from either field's statuses list).
  def call_status(number, status)
    Rails.logger.info("[WhatsappCloud] #{number.instance} call #{status['id']} status #{status['status']}")
    record = WhatsappCall.find_by(call_id: status['id'].to_s, instance: number.instance)
    return unless record

    case status['status'].to_s.upcase
    when 'RINGING' then record.broadcast('ringing') if record.move_to!('ringing')
    when 'ACCEPTED' then record.broadcast('answered') if record.move_to!('answered', answered_at: Time.current)
    when 'REJECTED' then record.finish!(final: 'rejected')
    end
  end

  # The customer's number in a call event: whichever side is not the
  # business. Meta's samples disagree on which of from / to that is.
  def customer_phone(number, call, value)
    business = [value.dig('metadata', 'display_phone_number'), number.phone].map { |p| p.to_s.delete('^0-9') }.reject(&:blank?)
    sides = [call['from'], call['to']].map { |p| p.to_s.delete('^0-9') }.reject(&:blank?)
    sides.find { |p| business.none? { |b| b.end_with?(p.last(10)) } } || sides.first
  end

  def messages(number, value)
    names = Array(value['contacts']).to_h { |c| [c['wa_id'].to_s, c.dig('profile', 'name').to_s] }
    raws = Array(value['messages']).filter_map { |m| raw_for(m, names) }
    return 0 if raws.empty?

    WhatsappEventsEndpoint.process(number.instance, { 'event' => 'messages.upsert', 'instance' => number.instance, 'data' => raws })
    raws.size
  end

  def statuses(number, value)
    ticks = Array(value['statuses']).filter_map do |s|
      if s['type'] == 'call'
        call_status(number, s)
        next
      end
      if s['status'] == 'failed'
        error = Array(s['errors']).first || {}
        Rails.logger.warn("[WhatsappCloud] #{number.instance} message #{s['id']} failed: " \
                          "#{error['code']} #{error['title'] || error['message']}")
        next
      end
      tick = TICKS[s['status'].to_s]
      next unless tick && s['id'].present?

      { 'keyId' => s['id'].to_s, 'remoteJid' => "#{s['recipient_id'].to_s.delete('^0-9')}@s.whatsapp.net", 'status' => tick }
    end
    return 0 if ticks.empty?

    WhatsappEventsEndpoint.process(number.instance, { 'event' => 'messages.update', 'instance' => number.instance, 'data' => ticks })
    ticks.size
  end

  # One incoming Cloud API message as a record WhatsappInbox.message reads
  # (its 'stored' hash), or nil for what is not a message.
  def raw_for(message, names)
    return unless message.is_a?(Hash) && message['id'].present? && message['from'].present?
    return if SKIPPED.include?(message['type'].to_s)

    content = content_of(message)
    from = message['from'].to_s.delete('^0-9')
    ts = message['timestamp'].to_i
    ts = Time.current.to_i unless ts.positive?
    {
      'key' => { 'id' => message['id'].to_s, 'remoteJid' => "#{from}@s.whatsapp.net", 'fromMe' => false },
      'pushName' => names[from].presence, 'messageTimestamp' => ts, 'mediaRef' => content[:media_ref],
      'stored' => {
        id: message['id'].to_s, from_me: false, author: nil, text: content[:text].to_s, media: content[:media_ref].present?,
        kind: content[:kind], file_name: content[:file_name], thumb: nil, ts: ts, at: Time.zone.at(ts).iso8601, status: nil
      }
    }
  end

  # { text:, kind:, file_name:, media_ref: } for one message, by Meta's type.
  def content_of(message)
    type = message['type'].to_s
    part = message[type].is_a?(Hash) ? message[type] : {}
    case type
    when 'text' then { text: part['body'] }
    when 'image' then media(part, 'image', ['📷', part['caption'].presence || 'Photo'].join(' '))
    when 'video' then media(part, 'video', ['🎥', part['caption'].presence || 'Video'].join(' '))
    when 'audio' then media(part, 'audio', part['voice'] ? '🎤 Voice message' : '🎵 Audio')
    when 'sticker' then media(part, 'sticker', 'Sticker')
    when 'document'
      media(part, 'document', ['📄', part['filename'].presence || 'Document', part['caption'].presence].compact.join(' '))
        .merge(file_name: part['filename'].presence)
    when 'location' then { text: ['📍', part['name'].presence || part['address'].presence || 'Location'].join(' ') }
    when 'contacts'
      { text: "👤 #{Array(message['contacts']).first&.dig('name', 'formatted_name').presence || 'Contact'}" }
    when 'button' then { text: part['text'].presence || part['payload'].to_s }
    when 'interactive' then { text: interactive_text(part) }
    else { text: type.humanize.presence || 'Message' }
    end
  end

  def media(part, kind, text)
    { text: text, kind: kind, media_ref: part['id'].to_s.presence }
  end

  def interactive_text(part)
    reply = part['button_reply'] || part['list_reply']
    return reply['title'].to_s if reply.is_a?(Hash)
    return 'Form reply' if part['nfm_reply']

    if (call = part['call_permission_reply']).is_a?(Hash)
      return "📞 Call permission #{call['response'] == 'accept' ? 'given' : 'declined'}"
    end

    'Reply'
  end
end
