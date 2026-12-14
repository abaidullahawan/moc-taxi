# frozen_string_literal: true

class ContractVersion < ApplicationRecord
  self.table_name = 'contract_versions'

  acts_as_paranoid
  has_paper_trail ignore: %i[updated_at]

  belongs_to :contract, class_name: 'Contract'
  has_one_attached :file

  validates :position, presence: true, numericality: { only_integer: true, greater_than: 0 }
  validate :acceptable_file, if: -> { file.attached? }

  private

  def acceptable_file
    return unless file.blob

    if file.blob.byte_size > 15.megabytes
      errors.add(:file, 'is too large (max 15 MB)')
    end

    allowed = %w[
      application/pdf
      image/png image/jpeg image/jpg image/gif
      application/msword
      application/vnd.openxmlformats-officedocument.wordprocessingml.document
    ]
    errors.add(:file, 'has an unsupported type') unless allowed.include?(file.blob.content_type)
  end
end