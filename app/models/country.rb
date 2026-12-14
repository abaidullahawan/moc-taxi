class Country < ApplicationRecord
  acts_as_paranoid
  has_many:contacts

  has_paper_trail ignore: [:updated_at]

  before_validation :normalize_title

  validates :title, presence: true
  validate :title_must_be_unique

  # Pakistan is the default pick on forms. Seeded rows carry the ISO long name
  # ("The Islamic Republic of Pakistan", code PK); provisioned tenants get a
  # plain "Pakistan" with no code, so match either.
  def self.default_id
    where(code: 'PK').or(where('title LIKE ?', '%Pakistan%')).pick(:id)
  end

  private

  def normalize_title
    self.title = title.squish if title.present?
  end

  def title_must_be_unique
    return if title.blank?

    scope = Country.where('LOWER(title) = ?', title.downcase)
    scope = scope.where.not(id: id) if persisted?

    errors.add(:title, :country_already_exists, message: 'Country already exists') if scope.exists?
  end
end
