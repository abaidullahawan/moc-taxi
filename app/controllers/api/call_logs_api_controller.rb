module Api
  # Calls made or received on the phone.
  #
  #   POST /api/call-logs                     a call from the phone's log; matched to a
  #                                           lead by its number (CallLog#link_to_lead_by_phone)
  #   POST /api/leads/:lead_id/call_logs      a call made to one lead from the app:
  #                                           { called_at, duration, outcome, direction?,
  #                                             phone_number? }
  #
  # Saved under the caller (or X-Acting-User). Both take an Idempotency-Key.
  # Both also take own_number (or sim_number): the number of the SIM the call
  # was on, which the phone knows and the server does not. Left out, it is the
  # agent's own phone from their profile (users.phone), so the log can still
  # say which phone called which. Saved with channel 'phone'.
  # A call on a lead counts as the agent answering it for lead routing
  # (LeadAssignment#detect_response).
  class CallLogsApiController < ApplicationController
    include ApiTokenAuthenticatable
    include ApiLeadAccess
    include ApiIdempotency
    api_token_auth only: %i[create create_for_lead]

    before_action :require_lead_access!, only: %i[create_for_lead]
    idempotent only: %i[create create_for_lead]

    MAX_OUTCOME_LENGTH = 1_000

    # The app's words for a call's direction, mapped onto CallLog.call_types.
    CALL_TYPE_ALIASES = {
      'INCOMING' => %w[incoming inbound in received],
      'OUTGOING' => %w[outgoing outbound out dialed dialled],
      'MISSED'   => %w[missed rejected declined],
      'UNKNOWN'  => %w[unknown]
    }.flat_map { |type, words| words.map { |w| [w, type] } }.to_h.freeze

    # POST /api/call-logs
    # Body: { user_id, phone_number, call_duration, call_time, call_type, own_number? }
    # call_type (also read as `type` or `direction`) is inbound/outbound/missed
    # in any case; left out or unrecognised it is saved as UNKNOWN.
    def create
      body_user_id = params[:user_id].to_s

      if body_user_id.present? && body_user_id != @current_api_user.id.to_s
        return render json: { message: 'user_id does not match the authenticated user.' }, status: :forbidden
      end

      phone_number = params[:phone_number].to_s
      phone_number = 'unknown' if phone_number.blank?

      call_log = CallLog.new(
        user_id:      @current_api_user.id,
        caller_name:  phone_number,
        phone_number: phone_number,
        own_number:   own_number,
        channel:      'phone',
        call_type:    parse_call_type(params[:call_type].presence || params[:type].presence || params[:direction]),
        duration:     params[:call_duration].to_i,
        called_at:    parse_time(params[:call_time]) || Time.zone.now
      )

      if call_log.save
        render json: {
          message: 'Call log created.',
          call_log: {
            id:            call_log.id,
            user_id:       call_log.user_id.to_s,
            phone_number:  call_log.phone_number,
            own_number:    call_log.own_number,
            from_number:   call_log.from_number,
            to_number:     call_log.to_number,
            channel:       call_log.channel,
            call_type:     call_log.call_type,
            call_duration: call_log.duration,
            call_time:     call_log.called_at&.utc&.iso8601(3),
            lead_id:       call_log.lead_id,
            lead_name:     call_log.lead&.name
          }
        }, status: :created
      else
        render json: { message: 'Validation failed.', errors: call_log.errors.full_messages }, status: :unprocessable_entity
      end
    end

    # POST /api/leads/:lead_id/call_logs
    #   called_at (or call_time): when the call started, ISO 8601; now if left out
    #   duration (or call_duration): seconds
    #   outcome (or notes): what came of it, free text ("Interested, call Monday")
    #   direction (or call_type): outgoing (default) / incoming / missed
    #   phone_number: the number dialled; the lead's mobile if left out
    #   own_number (or sim_number): the SIM it was made on; the agent's phone if left out
    def create_for_lead
      lead = lead_scope.preload(:contact).find_by(id: params[:lead_id])
      return render json: { message: 'Lead not found.' }, status: :not_found unless lead

      outcome = (params[:outcome].presence || params[:notes]).to_s.strip.presence
      if outcome && outcome.length > MAX_OUTCOME_LENGTH
        return render json: { error: 'invalid', field: 'outcome', message: "outcome can be at most #{MAX_OUTCOME_LENGTH} characters." },
                      status: :unprocessable_entity
      end

      raw_time = params[:called_at].presence || params[:call_time].presence
      called_at = parse_time(raw_time)
      if raw_time && called_at.nil?
        return render json: { error: 'invalid', field: 'called_at', message: 'called_at must be an ISO 8601 time.' },
                      status: :unprocessable_entity
      end

      raw_duration = params.key?(:duration) ? params[:duration] : params[:call_duration]
      duration = raw_duration.blank? ? 0 : Integer(raw_duration.to_s, exception: false)
      unless duration && duration >= 0
        return render json: { error: 'invalid', field: 'duration', message: 'duration must be a whole number of seconds.' },
                      status: :unprocessable_entity
      end

      direction = params[:direction].presence || params[:call_type].presence || 'outgoing'
      phone = params[:phone_number].to_s.strip.presence || lead.contact&.mobile.presence || 'unknown'
      call_log = CallLog.new(user_id: @current_api_user.id, lead_id: lead.id, caller_name: lead.name.presence || phone,
                             phone_number: phone, own_number: own_number, channel: 'phone',
                             call_type: parse_call_type(direction), duration: duration,
                             notes: outcome, called_at: called_at || Time.zone.now)

      PaperTrail.request.whodunnit = @current_api_user.id
      if call_log.save
        render json: { message: 'Call log created.', call_log: lead_call_json(call_log, lead) }, status: :created
      else
        render json: { error: 'invalid', message: call_log.errors.full_messages.to_sentence,
                       errors: call_log.errors.full_messages }, status: :unprocessable_entity
      end
    end

    private

    def lead_call_json(call_log, lead)
      {
        id: call_log.id,
        lead_id: lead.id,
        lead_name: lead.name,
        user_id: call_log.user_id,
        user_name: @current_api_user.name,
        phone_number: call_log.phone_number,
        own_number: call_log.own_number,
        from_number: call_log.from_number,
        to_number: call_log.to_number,
        channel: call_log.channel,
        direction: call_log.call_type.to_s.downcase,
        duration: call_log.duration,
        outcome: call_log.notes,
        called_at: call_log.called_at&.iso8601,
        created_at: call_log.created_at&.iso8601
      }
    end

    # The company's side of the call: the SIM's number as the phone sent it,
    # else the agent's own phone on their profile; nil when neither is known.
    def own_number
      sent = (params[:own_number].presence || params[:sim_number]).to_s.strip
      sent = sent.presence || @current_api_user.try(:phone).to_s.strip
      sent.first(30).presence
    end

    def parse_call_type(raw)
      CALL_TYPE_ALIASES.fetch(raw.to_s.strip.downcase, 'UNKNOWN')
    end

    def parse_time(raw)
      return nil if raw.blank?
      Time.zone.parse(raw.to_s)
    rescue ArgumentError
      nil
    end
  end
end
