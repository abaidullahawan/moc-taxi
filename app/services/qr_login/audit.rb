# frozen_string_literal: true

module QrLogin
  # Writes QR sign-in events to the tenant's activity log (Logs page), as
  # PaperTrail versions of the ticket. The ticket row in the central database
  # already holds the same facts; this puts them where a company admin looks.
  #
  # The current connection must already be the user's tenant: the approve
  # request is signed in, so ApplicationController switched it; the claim
  # request switches it itself right after signing in (TicketsController).
  #
  # object_changes holds plain strings only, so LogsHelper#log_changeset can
  # safe_load it back.
  module Audit
    EVENTS = {
      approved: 'qr_approved',
      denied: 'qr_denied',
      login: 'qr_login'
    }.freeze

    LABELS = {
      approved: 'QR sign-in approved',
      denied: 'QR sign-in denied',
      login: 'QR sign-in completed'
    }.freeze

    module_function

    def record(event, ticket, user, ip:, user_agent:)
      details = {
        'action' => LABELS.fetch(event),
        'user' => "#{user.name} (#{user.email})",
        'device' => DeviceInfo.label(user_agent),
        'ip' => ip.to_s,
        'ticket' => "#{ticket.kind} ##{ticket.id}"
      }
      details['requesting_device'] = DeviceInfo.label(ticket.requester_user_agent) if event != :login
      details['requesting_ip'] = ticket.requester_ip.to_s if event != :login

      PaperTrail::Version.create!(
        item_type: 'QrLoginTicket',
        item_id: ticket.id,
        event: EVENTS.fetch(event),
        whodunnit: user.id.to_s,
        object_changes: details.transform_values { |v| [nil, v] }.to_yaml,
        created_at: Time.current
      )
    rescue StandardError => e
      # A sign-in must not fail because the log write did; the ticket row is
      # still the record of it.
      Rails.logger.error("QrLogin::Audit #{event} for ticket #{ticket&.id} failed: #{e.class}: #{e.message}")
      Bugsnag.notify(e) if defined?(Bugsnag)
      nil
    end
  end
end
