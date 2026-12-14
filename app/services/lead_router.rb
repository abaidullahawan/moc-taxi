# frozen_string_literal: true

# One pass of lead routing over the CURRENT tenant's open hand-offs
# (LeadAssignment rows with a deadline). Run every minute by LeadRoutingJob.
#
# For each open row:
#   * the assignee has responded (LeadAssignment#detect_response) -> closed as
#     `responded`, whether or not the deadline has passed yet, so the report
#     shows it straight away;
#   * past the deadline with no response -> closed as `timed_out` and the
#     lead goes to the next member of its project's active pool (or the
#     fallback pool from the settings), skipping everyone who already let it
#     go unanswered in this run of hand-offs;
#   * nobody left to try, or `max_attempts` people already tried -> closed as
#     `escalated`: the lead stays with its last holder, the pool's manager is
#     told, and the Lead Response report flags it.
#
# Nothing happens outside office hours (LeadRoutingSettings): deadlines are
# counted in office minutes, and a lead is never moved while the office is shut.
class LeadRouter
  BATCH = 500

  attr_reader :settings, :tenant, :now, :stats

  def initialize(tenant:, settings: LeadRoutingSettings.current, now: Time.current)
    @tenant = tenant
    @settings = settings
    @now = now
    @stats = Hash.new(0)
  end

  def call
    return stats unless LeadAssignment.available? && settings.enabled?
    return stats unless settings.open_at?(now)

    LeadAssignment.waiting.timed.order(:due_at).limit(BATCH).each do |row|
      process(row)
    rescue StandardError => e
      stats[:errors] += 1
      Rails.logger.error("[LeadRouter] #{tenant} assignment ##{row.id}: #{e.class}: #{e.message}")
    end
    stats
  end

  def process(row)
    lead = Lead.find_by(id: row.lead_id)
    # Archived since, or moved by something that skipped Lead's callbacks.
    return close(row, 'cancelled') if lead.nil?
    return close(row, 'reassigned') if lead.assigned_to_id.to_i != row.user_id

    if (response = row.detect_response)
      row.update_columns(outcome: 'responded', responded_at: response.first, response_kind: response.last,
                         closed_at: now, updated_at: now)
      stats[:responded] += 1
      return
    end
    return if row.due_at > now
    # Someone else moved it on from New: it is being worked, leave it.
    return close(row, 'cancelled') unless LeadAssignment.routable?(lead, settings)

    reassign(row, lead)
  end

  private

  def reassign(row, lead)
    tried = row.chain.pluck(:user_id).uniq
    pool = pool_for(lead)
    next_id = pool.next_assignee_id(exclude: tried) if pool && tried.size < settings.max_attempts
    return escalate(row, lead, pool) if next_id.blank?

    row.close!('timed_out', now: now)
    lead.assignment_source = 'auto_reassign'
    lead.assigned_to_id = next_id
    lead.save!(validate: false)
    stats[:reassigned] += 1

    notify(row.user_id, title: 'Lead moved to a colleague',
                        body: "#{lead_label(lead)} — no response within #{settings.timeout_minutes} min",
                        lead: lead)
  end

  def escalate(row, lead, pool)
    row.close!('escalated', now: now)
    stats[:escalated] += 1

    manager = pool&.manager_id
    return if manager.blank? || manager == row.user_id

    notify(manager, title: 'Lead not picked up',
                    body: "#{lead_label(lead)} — #{row.chain.count} #{'agent'.pluralize(row.chain.count)} did not respond",
                    lead: lead)
  end

  def pool_for(lead)
    Pool.for_lead_project(lead.lead_project_id, settings: settings)
  end

  def close(row, outcome)
    row.close!(outcome, now: now)
    stats[outcome.to_sym] += 1
  end

  def lead_label(lead)
    lead.name.to_s.squish.truncate(60).presence || "Lead ##{lead.id}"
  end

  # Best-effort, like every other push: no keys or no subscription is silence.
  def notify(user_id, title:, body:, lead:)
    return unless WebPushNotifier.configured?

    url = Rails.application.routes.url_helpers.push_open_lead_path(tenant: tenant, id: lead.id)
    WebPushNotifier.deliver(user_id, title: title, body: body, url: url, tag: "lead-route-#{tenant}-#{lead.id}")
  rescue StandardError => e
    Rails.logger.error("[LeadRouter] push to user #{user_id} failed: #{e.class}: #{e.message}")
  end
end
