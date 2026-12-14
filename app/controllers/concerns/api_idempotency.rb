# frozen_string_literal: true

# Idempotency-Key on API creates, so a retry after a timeout does not make a
# second note, lead, follow-up, call log or WhatsApp message.
#
#   Idempotency-Key: 6f1c2a9e-...   any string up to 255 characters
#
# The first request with a key runs as usual and its reply is kept for
# TTL. The same key again (same user, same path, same body) gets that reply
# back without running anything, with the header Idempotent-Replayed: true.
# The key sent with a different body is a 422 (idempotency_key_reused); while
# the first request is still running a repeat is a 409
# (request_in_progress), to retry shortly. A 5xx is not kept, so the request
# can be retried with the same key. No header: no change.
#
# Kept in Rails.cache (a file store shared by the Passenger processes in
# production).
#
#   include ApiIdempotency
#   idempotent only: %i[create]
#
# Include after ApiTokenAuthenticatable: the key is scoped to the token's
# company and user.
module ApiIdempotency
  extend ActiveSupport::Concern

  HEADER = 'Idempotency-Key'
  TTL = 24.hours
  # How long a request may hold its key before a repeat may run again.
  PENDING_TTL = 2.minutes
  MAX_KEY_LENGTH = 255

  class_methods do
    def idempotent(only:)
      around_action :with_idempotency_key, only: only
    end
  end

  private

  def with_idempotency_key
    key = request.headers[HEADER].to_s.strip
    return yield if key.empty?

    if key.length > MAX_KEY_LENGTH
      return render json: { error: 'invalid', field: HEADER, message: "#{HEADER} can be at most #{MAX_KEY_LENGTH} characters." },
                    status: :unprocessable_entity
    end

    cache_key = "api-idempotency/#{@api_company}/#{@current_api_user&.id}/#{Digest::SHA256.hexdigest(key)}"
    fingerprint = Digest::SHA256.hexdigest("#{request.method} #{request.path}\n#{request.raw_post}")

    if (kept = Rails.cache.read(cache_key))
      return replay_idempotent(kept, fingerprint)
    end
    unless Rails.cache.write(cache_key, { 'state' => 'pending', 'fingerprint' => fingerprint },
                             unless_exist: true, expires_in: PENDING_TTL)
      return replay_idempotent(Rails.cache.read(cache_key) || { 'state' => 'pending' }, fingerprint)
    end

    finished = false
    begin
      yield
      finished = true
    ensure
      if finished && response.status < 500
        Rails.cache.write(cache_key, { 'state' => 'done', 'fingerprint' => fingerprint, 'status' => response.status,
                                       'body' => response.body, 'content_type' => response.media_type },
                          expires_in: TTL)
      else
        Rails.cache.delete(cache_key)
      end
    end
  end

  def replay_idempotent(kept, fingerprint)
    if kept['fingerprint'].present? && kept['fingerprint'] != fingerprint
      return render json: { error: 'idempotency_key_reused',
                            message: "This #{HEADER} was already used for a different request." },
                    status: :unprocessable_entity
    end
    if kept['state'] != 'done'
      return render json: { error: 'request_in_progress',
                            message: 'A request with this Idempotency-Key is still running. Retry shortly.' },
                    status: :conflict
    end

    response.headers['Idempotent-Replayed'] = 'true'
    render body: kept['body'], status: kept['status'], content_type: kept['content_type'].presence || 'application/json'
  end
end
