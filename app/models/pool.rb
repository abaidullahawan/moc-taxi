# frozen_string_literal: true

# A Pool is a group of team members assigned to a single Project.
# A team member (User) can belong to many pools.
class Pool < ApplicationRecord
  acts_as_paranoid
  has_paper_trail ignore: [:updated_at]

  # Optional. A pool WITH a project auto-assigns that project's new leads
  # (Lead#auto_assign_from_pool); a pool without one is the general pool for
  # leads with no project (or a project with no pool) -- see for_lead_project.
  belongs_to :lead_project, optional: true
  belongs_to :manager, class_name: 'User', optional: true, foreign_key: 'manager_id'

  has_many :pool_members, dependent: :destroy

  # How work is distributed across the pool's members.
  enum rule: { round_robin: 0, random: 1 }

  RULE_DESCRIPTIONS = {
    'round_robin' => 'Work is handed to members one at a time, in turn, cycling through the pool so everyone gets an even share.',
    'random'      => 'Work is handed to a randomly chosen member of the pool each time.'
  }.freeze

  def rule_description
    RULE_DESCRIPTIONS[rule]
  end

  # The pool that hands out a lead of this project, used both when a lead
  # arrives (Lead#auto_assign_from_pool) and when it is moved on (LeadRouter):
  #   1. the project's own active pool;
  #   2. else the fallback pool picked in the lead routing settings;
  #   3. else the company's active pool with no project (the oldest, if
  #      several) -- a general pool. Without this, a company whose only pool
  #      has no project (Facebook leads rarely carry one) got every lead
  #      unassigned unless someone also found the routing settings.
  def self.for_lead_project(lead_project_id, settings: LeadRoutingSettings.current)
    (lead_project_id.present? && active.find_by(lead_project_id: lead_project_id)) ||
      settings.fallback_pool ||
      active.where(lead_project_id: nil).order(:id).first
  end

  # Whether the pool is active or inactive.
  enum status: { active: 0, inactive: 1 }

  validates :name, presence: true
  validates :code, uniqueness: true, allow_nil: true, allow_blank: true
  validate :one_active_pool_per_project, if: :active?

  # NOTE: Users live in the central database (User.establish_connection), while
  # pools/pool_members are per-company. A has_many :through would emit a SQL JOIN
  # against the company DB's users table (which is empty), returning nothing.
  # So we bridge the two connections manually: read user_ids from pool_members
  # (company DB), then load Users by id (central DB).
  def member_ids
    pool_members.pluck(:user_id)
  end

  def members
    User.where(id: member_ids)
  end

  def members_count
    pool_members.count
  end

  # `exclude`: members not to pick (LeadRouter passes the people who already
  # let this lead go unanswered). Round robin walks on past them, so the
  # rotation still advances evenly.
  def next_assignee_id(exclude: [])
    ids = User.where(id: member_ids).order(:id).pluck(:id)
    return nil if ids.blank?

    skip = Array(exclude).map(&:to_i)
    return nil if (ids - skip).empty?

    if round_robin?
      # Atomically advance the cursor so concurrent lead arrivals don't collide
      # on the same position. assign_cursor holds the next index to use.
      index = with_lock do
        current = assign_cursor % ids.size
        current = (current + 1) % ids.size while skip.include?(ids[current])
        update_column(:assign_cursor, (current + 1) % ids.size)
        current
      end
      ids[index]
    else
      (ids - skip).sample
    end
  end

  private

  def one_active_pool_per_project
    return if lead_project_id.blank?

    siblings = Pool.active.where(lead_project_id: lead_project_id)
    siblings = siblings.where.not(id: id) if persisted?
    if siblings.exists?
      errors.add(:lead_project_id, 'already has an active pool. A project can have only one active pool.')
    end
  end
end
