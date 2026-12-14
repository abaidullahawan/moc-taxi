# Platform-level complaints for developer review.
# Pinned to the CENTRAL database (like User/Subscription) so a developer
# always sees complaints from every company, regardless of the current tenant DB.
class Complaint < ApplicationRecord
  establish_connection "#{Rails.env}".to_sym

  acts_as_paranoid
  has_paper_trail ignore: [:updated_at]

  PRIORITIES = %w[low medium high urgent].freeze
  CATEGORIES = %w[bug feature_request ui billing other].freeze
  STATUSES = %w[open in_progress resolved closed].freeze

  belongs_to :user
  belongs_to :responded_by, class_name: 'User', optional: true
  has_many :complaint_responses, -> { order(created_at: :asc) }, dependent: :destroy, inverse_of: :complaint

  has_one_attached :attachment

  validates :title, :description, presence: true
  validates :priority, inclusion: { in: PRIORITIES }
  validates :category, inclusion: { in: CATEGORIES }
  validates :status, inclusion: { in: STATUSES }

  before_validation :set_defaults, on: :create

  def self.ransackable_attributes(_auth_object = nil)
    %w[id title description priority category status user_id responded_by_id company_type created_at updated_at responded_at]
  end

  def self.ransackable_associations(_auth_object = nil)
    %w[user responded_by complaint_responses]
  end

  def add_developer_response!(body:, responder:)
    text = body.to_s.strip
    return if text.blank?

    complaint_responses.create!(body: text, user: responder)
    update!(
      developer_response: text,
      responded_by: responder,
      responded_at: Time.current
    )
  end

  private

  def set_defaults
    self.priority = 'medium' if priority.blank?
    self.category = 'other' if category.blank?
    self.status = 'open' if status.blank?
  end
end
