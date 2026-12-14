# app/models/keepr/journal.rb
class KeeprJournal < Keepr::Journal
    acts_as_paranoid
    has_many :keepr_postings, -> { order(amount: :desc) },
    class_name: 'Keepr::Posting', foreign_key: 'keepr_journal_id', dependent: :destroy    
    accepts_nested_attributes_for :keepr_postings, allow_destroy: true, reject_if: :all_blank

    # Ransack 4 requires an explicit allowlist. ApplicationRecord restores the
    # old permit-everything behaviour app-wide, but this model descends from
    # Keepr::Journal — a gem class — so it never inherited that, and every sort
    # link and search on the index raised RuntimeError.
    def self.ransackable_attributes(_auth_object = nil)
        %w[id number date subject note permanent created_at updated_at deleted_at]
    end

    def self.ransackable_associations(_auth_object = nil)
        %w[keepr_postings]
    end
end