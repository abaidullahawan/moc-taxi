# frozen_string_literal: true

class Contract < ApplicationRecord
  self.table_name = 'contracts'

  CONTRACTABLE_TYPES = %w[User SysUser Staff].freeze

  acts_as_paranoid
  has_paper_trail ignore: %i[updated_at]

  belongs_to :contract_type, class_name: 'ContractType'
  belongs_to :contractable, polymorphic: true
  belongs_to :party_b, polymorphic: true

  has_one_attached :document
  has_many :contract_versions, class_name: 'ContractVersion', dependent: :destroy
  has_many :follow_ups, as: :followable, dependent: :destroy

  enum status: { draft: 0, active: 1, expired: 2, terminated: 3 }

  validates :contract_type, presence: true
  validates :contractable, presence: true
  validates :party_b, presence: true
  validates :contractable_type, inclusion: { in: CONTRACTABLE_TYPES }
  validates :party_b_type, inclusion: { in: CONTRACTABLE_TYPES }
  validates :reference_code, uniqueness: { allow_blank: true, case_sensitive: false }
  validate :acceptable_document, if: -> { document.attached? }
  validate :parties_must_differ

  scope :for_contractable, lambda { |record|
    where(contractable_type: record.class.name, contractable_id: record.id)
  }
  scope :involving, lambda { |record|
    where(
      '(contractable_type = ? AND contractable_id = ?) OR (party_b_type = ? AND party_b_id = ?)',
      record.class.name, record.id, record.class.name, record.id
    )
  }
  scope :expiring_before, lambda { |date|
    where.not(expires_on: nil).where('expires_on <= ?', date)
  }
  scope :expiring_within_days, lambda { |n|
    range = Date.current..(Date.current + n.days)
    where.not(expires_on: nil).where(expires_on: range)
  }

  after_commit :sync_initial_version_from_document, on: :create
  after_commit :create_expiry_follow_up, on: :create

  def self.ransackable_attributes(_auth_object = nil)
    %w[
      id title reference_code status effective_on expires_on notes
      contract_type_id contractable_type contractable_id party_b_type party_b_id created_by_id
      created_at updated_at deleted_at
    ]
  end

  def self.ransackable_associations(_auth_object = nil)
    %w[contract_type contractable party_b follow_ups]
  end

  def self.contractable_class_for_param(type)
    return unless type.present? && CONTRACTABLE_TYPES.include?(type)

    type.constantize
  end

  def party_a_caption
    party_caption(
      resolve_polymorphic_party(:contractable, contractable_type, contractable_id),
      contractable_type,
      contractable_id
    )
  end

  def party_b_caption
    party_caption(
      resolve_polymorphic_party(:party_b, party_b_type, party_b_id),
      party_b_type,
      party_b_id
    )
  end

  private

  # Default belongs_to skips soft-deleted SysUser/Staff/User; unscoped still resolves for display.
  def resolve_polymorphic_party(association_name, type_name, id)
    record = public_send(association_name)
    return record if record.present?

    type_str = type_name.to_s.presence
    raw_id = id
    return nil if type_str.blank? || party_fk_blank?(raw_id)

    klass = self.class.contractable_class_for_param(type_str)
    return nil unless klass

    rel = klass.respond_to?(:unscoped) ? klass.unscoped : klass
    rel.find_by(id: raw_id)
  end

  def party_display_name(record)
    case record
    when User
      [record.name, record.user_name, record.email].find(&:presence)
    when SysUser
      [record.code, record.name].map(&:presence).compact.then { |p| p.any? ? p.join(' — ') : nil }
    when Staff
      [record.code, record.name].map(&:presence).compact.then { |p| p.any? ? p.join(' — ') : nil } ||
        (record.respond_to?(:coded_full_name) ? record.coded_full_name.presence : nil)
    else
      record.respond_to?(:name) ? record.name.presence : nil
    end
  end

  def party_fk_blank?(raw_id)
    raw_id.nil? || (raw_id.respond_to?(:empty?) && raw_id.empty?)
  end

  def party_caption(record, _type_name, id)
    id_part = party_fk_blank?(id) ? nil : id.to_s
    label = record ? party_display_name(record) : nil

    if label.present?
      label
    elsif id_part.present?
      "##{id_part}"
    else
      '—'
    end
  end

  def parties_must_differ
    return unless contractable_type.present? && contractable_id.present?
    return unless party_b_type.present? && party_b_id.present?

    return unless contractable_type == party_b_type && contractable_id.to_i == party_b_id.to_i

    errors.add(:base, 'Party A and Party B must be different')
  end

  def sync_initial_version_from_document
    return unless document.attached?
    return if contract_versions.exists?

    cv = contract_versions.create!(position: 1, created_by_id: created_by_id)
    cv.file.attach(document.blob)
  end

  def create_expiry_follow_up
    return if expires_on.blank?

    follow_ups.create!(
      reminder_type: :contracts,
      date: expires_on.in_time_zone.beginning_of_day,
      created_by: created_by_id,
      assigned_to_id: created_by_id,
      comment: title.present? ? "#{title} — Contract expiry" : 'Contract expiry'
    )
  rescue ActiveRecord::RecordInvalid => e
    Rails.logger.warn("[Contract##{id}] expiry follow-up failed: #{e.record.errors.full_messages.join(', ')}")
  end

  def acceptable_document
    return unless document.blob

    if document.blob.byte_size > 15.megabytes
      errors.add(:document, 'is too large (max 15 MB)')
    end

    allowed = %w[
      application/pdf
      image/png image/jpeg image/jpg image/gif
      application/msword
      application/vnd.openxmlformats-officedocument.wordprocessingml.document
    ]
    errors.add(:document, 'has an unsupported type') unless allowed.include?(document.blob.content_type)
  end
end