class Lead < ApplicationRecord
  acts_as_paranoid
  has_one_attached :profile_image
  has_paper_trail ignore: [:updated_at]
  belongs_to :deal_type, optional: true
  belongs_to :lead_project, optional: true
  belongs_to :assigned_user, class_name: 'User', foreign_key: 'assigned_to_id', optional: true
  belongs_to :lead_status, optional: true
  belongs_to :client_status, optional: true
  belongs_to :lead_source, optional: true
  
  has_one :contact, as: :contactable, dependent: :destroy
  has_many :follow_ups, as: :followable, dependent: :destroy
  has_many :notes, as: :notable, dependent: :destroy
  # Linked by CallLog when a call's number matches this lead's contact.
  has_many :call_logs
  
  accepts_nested_attributes_for :contact
  accepts_nested_attributes_for :notes, allow_destroy: true
  accepts_nested_attributes_for :follow_ups, allow_destroy: true
  
  before_validation :assign_code, if: -> { code.blank? }
  validates_uniqueness_of :code, allow_nil: true
  validates :name, presence: true
  validate :assigned_to_id_must_reference_user, if: -> { assigned_to_id.present? }

  # Check assignee on User's connection. User may use `establish_connection` to a different DB than Lead;
  # querying `users` via Lead.connection can return no row even when the user exists.
  def self.assignee_user_id_valid_on_connection?(user_id)
    uid = user_id.to_i
    return false if uid <= 0

    User.exists?(id: uid)
  end

  # First three letters of the name (LED when it has none) plus the lowest free
  # four-digit counter: "Ali Khan" -> ALI0001, ALI0002, ... Archived leads
  # still hold their codes, so they are counted too. One query (FirstFreeCode):
  # the new-lead form calls this while the name is typed (#next_code).
  def self.generate_code(name)
    base_code = name.to_s.gsub(/[^a-zA-Z0-9]/, '').first(3).upcase.presence || 'LED'
    FirstFreeCode.call(with_deleted, base_code)
  end

  # before_save { ntn&.downcase! if ntn.present? }
  
  ransacker :cms_data do
    Arel.sql("leads.cms_data")
  end
  
  # Free-text details the lead arrived with (the Google Sheet's extra_data,
  # or SysUser#gst for leads migrated from /crms).
  def short_details
    cms_data.try(:[], 'short_details').presence
  end

  # Keys whose values are shown as entered rather than downcased.
  CMS_DATA_KEEP_CASE = %w[client_status short_details].freeze

  def lead_cms_data
    return unless cms_data.present?

    data = {}
    cms_data.each do |k, v|
      if CMS_DATA_KEEP_CASE.include?(k)
        data[k] = v
        next
      end

      data[k] = v.is_a?(String) ? v.downcase : v
    end
    update_columns(cms_data: data)
  end
  
  after_update :lead_cms_data
  after_create :auto_assign_from_pool
  after_create_commit :schedule_new_lead_alert
  # One callback, so the order is explicit: the assignment is tracked first
  # and the push can then say when the lead must be answered by.
  after_commit :after_assignment_commit, on: %i[create update]
  before_save :touch_assigned_at, if: :will_save_change_to_assigned_to_id?
  before_save :reset_board_position, if: :will_save_change_to_lead_status_id?

  # How the current assignee got the lead, for LeadAssignment: 'pool' (set by
  # auto_assign_from_pool), 'auto_reassign' (set by LeadRouter); anything else
  # is a person assigning it.
  attr_accessor :assignment_source

  # Set by LeadIntake for a Lead Automation whose "Who gets the lead" is
  # Unassigned: the lead must land in Unassigned Leads, not go to a pool.
  attr_accessor :skip_pool_assignment

  # The deadline LeadAssignment gave this assignment, when routing is on.
  attr_reader :response_due_at

  private

  def after_assignment_commit
    track_assignment
    notify_assignee
  ensure
    self.assignment_source = nil
    @response_due_at = nil
  end

  # Opens a LeadAssignment row for the new assignee (and closes the last one)
  # whenever the assignee changes. Best-effort, like the push: a missing
  # table on a tenant not yet migrated, or any other problem, must never fail
  # a lead save. Back-dated leads from the CRM migrator are history.
  def track_assignment
    return if deleted_at.present?
    return unless previously_new_record? || saved_change_to_assigned_to_id?
    return if previously_new_record? && assigned_to_id.blank?
    return if previously_new_record? && created_at && created_at < NewLeadAlertJob::MAX_AGE.ago
    return unless LeadAssignment.available?

    row = LeadAssignment.record!(self, source: assignment_source.presence || 'manual',
                                       by: PaperTrail.request.whodunnit.to_s[/\A\d+\z/])
    @response_due_at = row&.due_at
  rescue StandardError => e
    Rails.logger.error("Lead assignment not tracked for lead ##{id}: #{e.class} - #{e.message}")
  end

  # A status changed anywhere but the board (the form, bulk update) carries no
  # place in the new column, so the lead falls back to newest-first order
  # there. The board sets board_position itself alongside the status.
  def reset_board_position
    return unless has_attribute?(:board_position)
    return if will_save_change_to_board_position?

    self.board_position = nil
  end

  # Email the company about its new leads (NewLeadAlertJob). Best-effort: Redis
  # or Sidekiq being down must never fail lead creation, and the 09:00 daily
  # report still lists the lead.
  def schedule_new_lead_alert
    tenant = NewLeadAlertJob.tenant_for_database(self.class.connection_db_config.database)
    return if tenant.nil? # the default database, not a company

    NewLeadAlertJob.schedule(tenant)
  rescue StandardError => e
    Rails.logger.error("New lead alert not scheduled for lead ##{id}: #{e.class} - #{e.message}")
  end

  # Tell the agent a lead was just given to: a push notification
  # (LeadAssignmentPushJob) and, for companies with it on, a WhatsApp message
  # (LeadAgentAlertJob).
  # On create this covers both an assignee passed in and the pool's pick:
  # auto_assign_from_pool's update_columns skips dirty tracking, but the lead
  # is new either way. Leads back-dated on creation (the CRM migrator) are
  # history, as in NewLeadAlertJob, and assigning a lead to yourself is not
  # news. Best-effort, like the email alert, and one failing does not stop the
  # other.
  def notify_assignee
    return if assigned_to_id.blank? || deleted_at.present?
    return unless previously_new_record? || saved_change_to_assigned_to_id?
    return if previously_new_record? && created_at && created_at < NewLeadAlertJob::MAX_AGE.ago
    return if PaperTrail.request.whodunnit.to_s == assigned_to_id.to_s

    tenant = NewLeadAlertJob.tenant_for_database(self.class.connection_db_config.database)
    begin
      LeadAssignmentPushJob.enqueue(tenant, assigned_to_id, self) if tenant
    rescue StandardError => e
      Rails.logger.error("Lead assignment push not queued for lead ##{id}: #{e.class} - #{e.message}")
    end
    LeadAgentAlertJob.enqueue(tenant, assigned_to_id, self)
  rescue StandardError => e
    Rails.logger.error("Lead assignee not told on WhatsApp of lead ##{id}: #{e.class} - #{e.message}")
  end

  # A lead saved without a code (the API, Lead Automations, or a form left
  # blank) gets the next generated one.
  def assign_code
    self.code = self.class.generate_code(name)
  end

  def touch_assigned_at
    self.assigned_at = assigned_to_id.present? ? Time.current : nil
  end

  # When a lead arrives unassigned, hand it to a member of its project's active
  # pool using the pool's distribution rule (round_robin or random). A lead with
  # no project, or whose project has no active pool, goes to the fallback pool
  # from the lead routing settings -- the same pool LeadRouter falls back to.
  # Without that, Facebook/API leads that arrive with no project stayed
  # unassigned for good, and so were never routed either (no LeadAssignment).
  # Best-effort: any problem here must never block lead creation, so failures
  # are logged and swallowed. Respects an assignee that was provided at
  # creation time, and skip_pool_assignment (a Lead Automation set to
  # "Unassigned").
  def auto_assign_from_pool
    return if assigned_to_id.present?
    return if skip_pool_assignment

    pool = Pool.for_lead_project(lead_project_id)
    return if pool.nil?

    assignee_id = pool.next_assignee_id
    return if assignee_id.blank?

    # Assignee already validated against the User connection by the pool, so skip
    # validations to avoid unrelated legacy data issues blocking the assignment.
    # Use update_column to avoid re-triggering this callback.
    update_columns(assigned_to_id: assignee_id, assigned_at: Time.current)
    self.assignment_source = 'pool'
  rescue StandardError => e
    Rails.logger.error("Lead auto-assign from pool failed for lead ##{id}: #{e.class} - #{e.message}")
  end

  def assigned_to_id_must_reference_user
    id = assigned_to_id.to_i
    if id <= 0 || !self.class.assignee_user_id_valid_on_connection?(id)
      errors.add(:assigned_to_id, 'must be a valid user')
    end
  end
end

