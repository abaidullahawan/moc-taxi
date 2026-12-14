# frozen_string_literal: true

# Live updates for Inbox → Messenger / Instagram, like WhatsappLive:
#
#   Meta ──webhook──▶ FacebookLeadsEndpoint ──▶ SocialInbox.capture
#                                                  └─ .broadcast ─▶ SocialInboxChannel ─▶ the inbox page
#
# One stream per company. The page is handed a signed ticket naming its
# company (SocialInboxController#conversations), and the channel only checks
# the signature: no database access on the socket, and the webhook never
# switches tenant databases.
module SocialLive
  TICKET_TTL = 24.hours

  module_function

  def stream(company)
    "social-inbox:#{company}"
  end

  def ticket(company)
    verifier.generate(company.to_s, purpose: :social_live, expires_in: TICKET_TTL)
  end

  def stream_for_ticket(ticket)
    company = verifier.verified(ticket.to_s, purpose: :social_live)
    stream(company) if company.is_a?(String) && company.present?
  rescue ArgumentError
    nil
  end

  # payload: { type: 'message', conversation: <row>, message: <message> }
  #       or { type: 'conversation', conversation: <row> }
  #       or { type: 'status', conversation_id:, status: }
  def broadcast(company, payload)
    ActionCable.server.broadcast(stream(company), payload)
  rescue StandardError => e
    Rails.logger.warn("[SocialLive] broadcast #{company}: #{e.class}: #{e.message}")
  end

  def verifier
    Rails.application.message_verifier(:social_live)
  end
end
