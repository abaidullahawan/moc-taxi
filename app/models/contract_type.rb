# frozen_string_literal: true

class ContractType < ApplicationRecord
  self.table_name = 'contract_types'

  acts_as_paranoid
  has_paper_trail ignore: %i[updated_at]

  has_many :contracts, class_name: 'Contract', dependent: :restrict_with_error

  validates :code, presence: true, uniqueness: { case_sensitive: false }
  validates :name, presence: true

  scope :ordered, -> { order(position: :asc, name: :asc) }

  def self.ransackable_attributes(_auth_object = nil)
    %w[id code name description position created_at updated_at deleted_at]
  end

  def self.ransackable_associations(_auth_object = nil)
    []
  end
end

