class Department < ApplicationRecord
  acts_as_paranoid
  has_many :staffs
  validates_uniqueness_of :code

  has_paper_trail ignore: [:updated_at]

  before_validation :normalize_title

  validates :title, presence: true
  validate :title_must_be_unique

  private

  def normalize_title
    self.title = title.squish if title.present?
  end

  def title_must_be_unique
    return if title.blank?

    scope = Department.where('LOWER(title) = ?', title.downcase)
    scope = scope.where.not(id: id) if persisted?

    errors.add(:title, :department_already_exists, message: 'Department already exists') if scope.exists?
  end
end
