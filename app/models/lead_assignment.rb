# frozen_string_literal: true

# One hand-off of a lead to a person (see the create_lead_assignments
# migration). Lead#track_assignment opens a row every time a lead's assignee
# changes -- the form, bulk assign, the API, a pool's pick on creation, or
# LeadRoutingJob moving it on -- and closes the previous one.
#
# A row has a deadline (due_at) only when lead routing was on and the lead
# qualified at the time (LeadRoutingSettings). LeadRoutingJob checks the open
# rows past their deadline: a response closes the row as `responded`; none
# closes it as `timed_out` and the lead goes to the next pool member, or, with
# nobody left to try, as `escalated` (the lead stays put and the Lead Response
# report flags it).
#
# A response is something the ASSIGNEE did on the lead after it reached them
# (see #detect_response): a note, a follow-up, a call logged against the
# lead, or a change of deal/client status. Someone else working the lead does
# not count for them. Opening the lead does not count either.
class LeadAssignment < ApplicationRecord
  OUTCOMES = {
    'open' => 'Waiting',
    'responded' => 'Responded',
    'timed_out' => 'No response',
    'escalated' => 'Nobody responded',
    'reassigned' => 'Moved by hand',
    'cancelled' => 'Stopped'
  }.freeze

  SOURCES = {
    'manual' => 'Assigned',
    'pool' => 'Pool',
    'auto_reassign' => 'Auto-reassigned',
    'automation' => 'Automation',
    'api' => 'API'
  }.freeze

  RESPONSE_KINDS = {
    'note' => 'Note',
    'follow_up' => 'Follow-up',
    'call' => 'Call',
    'status' => 'Status change'
  }.freeze

  belongs_to :lead, -> { with_deleted }, optional: true
  belongs_to :user, optional: true
  belongs_to :assigned_by, class_name: 'User', optional: true

  # Not named `open`: that would shadow Kernel#open on the class.
  scope :waiting, -> { where(outcome: 'open') }
  scope :timed, -> { where.not(due_at: nil) }
  scope :missed, -> { where(outcome: %w[timed_out escalated]) }

  # Tenants migrate one at a time, so this table can be missing on one while
  # the code is live. Callers treat a missing table as "routing not set up".
  def self.available?
    table_exists?
  rescue ActiveRecord::StatementInvalid
    false
  end

  # Called by Lead#track_assignment after a lead's assignee changed. Closes
  # whatever was open for the lead and, when it now has an assignee, opens a
  # row for them. `source` is 'auto_reassign' from LeadRoutingJob (which closes
  # the previous row itself first), 'pool' for a pool's pick on creation.
  def self.record!(lead, source:, by: nil, settings: nil, now: Time.current)
    previous = where(lead_id: lead.id).order(:id).last
    where(lead_id: lead.id, outcome: 'open').find_each do |row|
      row.close!('reassigned', now: now)
    end
    return if lead.assigned_to_id.blank?

    settings ||= LeadRoutingSettings.current
    attempt = source == 'auto_reassign' && previous ? previous.attempt + 1 : 1
    # Taking a lead yourself (or creating one, which assigns it to you) is not
    # a hand-off anyone waits on, so it gets no clock.
    self_assigned = by.present? && by.to_i == lead.assigned_to_id.to_i
    due = settings.add_office_minutes(now, settings.timeout_minutes) if settings.enabled? && !self_assigned && routable?(lead, settings)

    create!(lead_id: lead.id, user_id: lead.assigned_to_id, assigned_by_id: by.presence&.to_i,
            source: SOURCES.key?(source) ? source : 'manual', attempt: attempt,
            assigned_at: now, due_at: due, outcome: 'open')
  end

  # Is this lead one the routing rules apply to? With "only new leads" on, a
  # lead somebody has already moved past the New stage stays with its holder.
  def self.routable?(lead, settings)
    return true unless settings.only_new_stage?

    lead.lead_status_id.blank? || CrmStageMap.current.stage_ids('new').include?(lead.lead_status_id)
  end

  # The rows of this lead's current run of hand-offs: from its last manual or
  # pool assignment through the automatic ones after it. People in it who did
  # not respond are not offered the lead again in the same run.
  def chain
    start = LeadAssignment.where(lead_id: lead_id).where.not(source: 'auto_reassign')
                          .where('id <= ?', id).maximum(:id) || id
    LeadAssignment.where(lead_id: lead_id).where('id >= ? AND id <= ?', start, id).order(:id)
  end

  def close!(outcome, now: Time.current)
    update_columns(outcome: outcome, closed_at: now, updated_at: now)
  end

  # [time, kind] of the assignee's first action on the lead since it reached
  # them, or nil. Read from the records themselves, so a note added through
  # the lead form, the notes page, the API or a phone's call log all count,
  # whichever path saved it.
  def detect_response
    return nil if lead_id.blank? || user_id.blank?

    uid = user_id
    since = assigned_at
    found = []

    notes = Note.where(notable_type: 'Lead', notable_id: lead_id).where('created_at >= ?', since)
    found << [first_by(notes, 'Note', uid), 'note']

    follow_ups = FollowUp.where(followable_type: 'Lead', followable_id: lead_id).where('created_at >= ?', since)
    found << [first_by(follow_ups, 'FollowUp', uid), 'follow_up']

    call = CallLog.where(lead_id: lead_id, user_id: uid).where('COALESCE(called_at, created_at) >= ?', since)
                  .minimum(Arel.sql('COALESCE(called_at, created_at)'))
    found << [call, 'call']

    status = PaperTrail::Version.where(item_type: 'Lead', item_id: lead_id, event: 'update', whodunnit: uid.to_s)
                                .where('created_at >= ?', since)
                                .where("object_changes LIKE '%lead_status_id%' OR object_changes LIKE '%client_status_id%'")
                                .minimum(:created_at)
    found << [status, 'status']

    found.select(&:first).min_by(&:first)
  end

  def outcome_label
    OUTCOMES[outcome] || outcome.to_s.humanize
  end

  def source_label
    SOURCES[source] || source.to_s.humanize
  end

  def response_label
    RESPONSE_KINDS[response_kind]
  end

  def late?
    due_at && responded_at && responded_at > due_at
  end

  private

  # The earliest of `rel`'s rows the assignee made: created_by is theirs, or,
  # for rows saved without created_by (notes nested in the lead form), the
  # PaperTrail create was theirs.
  def first_by(rel, item_type, uid)
    by_column = rel.where(created_by: uid).minimum(:created_at)
    ids = rel.where(created_by: nil).pluck(:id)
    by_version = if ids.any?
                   PaperTrail::Version.where(item_type: item_type, item_id: ids, event: 'create', whodunnit: uid.to_s)
                                      .minimum(:created_at)
                 end
    [by_column, by_version].compact.min
  end
end
