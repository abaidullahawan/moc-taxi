module CoreSeedFilter
  extend ActiveSupport::Concern

  CORE_SEED_IDS = [-1000, -2000, -3000, -4000, -5000].freeze

  included do
    scope :core_seeded, -> { where(id: CORE_SEED_IDS) }
    scope :excluding_core_seeds, -> { where.not(id: CORE_SEED_IDS) }
  end

  class_methods do
    def core_seed_ids
      CORE_SEED_IDS
    end
  end

  def core_seed_record?
    CORE_SEED_IDS.include?(id)
  end
end

