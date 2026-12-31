# frozen_string_literal: true

# POST /whatsapp-events: where Evolution sends its webhooks (WhatsappLive).
#
# A bare Rack endpoint rather than a controller, on purpose:
#   * no ApplicationController callbacks: no login, and no tenant database
#     switch (which is process-wide and must not happen off a user request);
#   * no "Parameters:" log line: the body carries message text and the
#     gateway's API key.
#
# Each body names its instance; the request must carry that instance's secret
# (WhatsappLive.token) in the X-Whatsapp-Token header, which only Evolution
# was given. It answers at once; the broadcast is in-process (ActionCable).
class WhatsappEventsEndpoint
  MAX_BODY = 2.megabytes

  def self.call(env)
    request = ActionDispatch::Request.new(env)
    return reply(413) if request.content_length.to_i > MAX_BODY

    body = JSON.parse(request.raw_post.presence || '{}')
    return reply(400) unless body.is_a?(Hash)

    instance = body['instance'].to_s
    return reply(401) unless WhatsappLive.valid_token?(instance, request.headers[WhatsappLive::HEADER])

    process(instance, body)
    reply(204)
  rescue JSON::ParserError
    reply(400)
  end

  # Everything an event leads to, once its sender is trusted. Also the path
  # for an official number's events (WhatsappCloudEvents), which arrive from
  # Meta and are reshaped as Evolution events first. Returns the broadcasts.
  def self.process(instance, body)
    if body['event'] == 'connection.update'
      WhatsappLive.note_connection(instance)
      # A number linked or dropped: the next card / dock load reads states afresh.
      EvolutionApi.forget_instances
    end
    # Numbers the messages name beside LIDs, first: the broadcast below names
    # @mentions with them (WhatsappMentions).
    remember_lids(instance, body)
    # The names saved in the phone, and before the broadcast for the same reason.
    WhatsappPhonebook.changed(instance, body)
    # instance: which number, for docks showing several at once.
    events = WhatsappLive.event_for(body).map { |event| event.merge(instance: instance) }
    events.each do |event|
      ActionCable.server.broadcast(WhatsappLive.stream(instance), event)
      # Also to that number's own stream, for docks limited to one lead's chat.
      ActionCable.server.broadcast(WhatsappLive.stream(instance, event[:phone]), event) if event[:phone]
    end
    keep(instance, body)
    # How late the messages came: a stalled link shows here first (WhatsappHealth).
    note_arrivals(instance, body)
    # The number's chat list moved: the next list load asks Evolution again.
    WhatsappChatList.changed(instance, body)
    # A chat label put on or off on the phone (WhatsappLabels).
    WhatsappLabels.changed(instance, body) if body['event'].to_s.start_with?('labels.')
    # A call to the phone, or the phone's call log (WhatsappPhoneCalls).
    WhatsappPhoneCalls.process(instance, body)
    # A group renamed on any member's phone: its new subject (WhatsappGroupNames).
    WhatsappGroupNames.changed(instance, body)
    # A new number's first message becomes a lead, for companies with that on.
    WhatsappAutoLead.consider(instance, body)
    # A reply calls off the messages scheduled to go out if they stayed quiet.
    WhatsappScheduledMessage.consider(instance, body)
    # A chat's first message gets the company's welcome, if it wrote one.
    # After keep, so the message being welcomed is already saved.
    WhatsappWelcome.consider(instance, body)
    # The event's name and what came of it; never its content.
    Rails.logger.info("[WhatsappEvents] #{instance} #{body['event']} → #{events.size} broadcast(s)")
    events
  end

  # Saves the event's messages and ticks (WhatsappMessage). Central database
  # only, through its own connection: this path still never switches tenant.
  # A failure costs the saved copy, never the live update or the 204.
  def self.keep(instance, body)
    WhatsappMessage.capture(instance, body)
  rescue StandardError => e
    Rails.logger.warn("[WhatsappEvents] #{instance} not saved: #{e.class}: #{e.message}")
  end

  def self.note_arrivals(instance, body)
    WhatsappHealth.note_arrivals(instance, body)
  rescue StandardError => e
    Rails.logger.warn("[WhatsappEvents] #{instance} arrivals not noted: #{e.class}: #{e.message}")
  end

  # A message's sender's number beside their LID (WhatsappMentions.remember).
  def self.remember_lids(instance, body)
    return unless %w[messages.upsert send.message].include?(body['event'].to_s)

    data = body['data']
    WhatsappMentions.remember(instance, Array.wrap(data.is_a?(Hash) && data.key?('messages') ? data['messages'] : data))
  end

  def self.reply(status)
    [status, { 'Content-Type' => 'text/plain' }, []]
  end
end
