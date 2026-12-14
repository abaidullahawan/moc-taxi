# frozen_string_literal: true

# A user allowed into a branch. A user with no rows may use every branch;
# developers, super admins and system operators always may (BranchAccess).
# user_id names a row of the main database's users table.
class BranchUser < ApplicationRecord
  belongs_to :branch

  validates :user_id, presence: true, uniqueness: { scope: :branch_id }

  # The branches +user+ is limited to; empty = all.
  def self.branch_ids_for(user)
    return [] unless user && Branch.available?

    where(user_id: user.id).pluck(:branch_id)
  end

  # Limits +user+ to +branch_ids+ (blank = all branches).
  def self.assign!(user, branch_ids)
    ids = Branch.where(id: Array(branch_ids).compact_blank.map(&:to_i)).pluck(:id)
    transaction do
      where(user_id: user.id).where.not(branch_id: ids).delete_all
      (ids - where(user_id: user.id).pluck(:branch_id)).each { |id| create!(user_id: user.id, branch_id: id) }
    end
  end
end
