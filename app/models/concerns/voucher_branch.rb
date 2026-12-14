# frozen_string_literal: true

# The branch a document belongs to (Branch): the one whose stock its lines
# move, and the one a user must be allowed into to see or change it.
#
# A new document takes the request's default branch unless the form named
# one (BranchAccess sets Current.default_branch_id). One made before branches
# existed has NULL, the main branch's (Branch.column_values reads it so).
# Tenants whose table has no branch_id (schemas differ) are left as they are.
module VoucherBranch
  extend ActiveSupport::Concern

  included do
    belongs_to :branch, -> { with_deleted }, optional: true
    # Reports and dashboards read only the user's branches (BranchReadScope).
    include BranchReadScope

    before_validation :default_branch, on: :create
    validate :branch_allowed

    # q[branch_key_eq]=<id>: the list filter. The main branch's documents made
    # before branches existed have no branch_id, so they read as its.
    ransacker :branch_key, type: :integer do |parent|
      Arel.sql("COALESCE(#{parent.table.name}.branch_id, #{Branch.main_id.to_i})")
    end
  end

  class_methods do
    # Documents in +ids+ (public branch ids; nil = all).
    def in_branches(ids)
      return all if ids.nil? || !branch_column? || BranchStock.all_branches?(ids)

      where(branch_id: Branch.column_values(ids))
    end

    def branch_column?
      column_names.include?('branch_id')
    end
  end

  def branch_title
    Branch.title_for(self[:branch_id]) if has_attribute?(:branch_id)
  end

  # Whether the user of this request may see and change the document.
  def in_allowed_branch?
    allowed = Current.allowed_branch_ids
    allowed.nil? || !has_attribute?(:branch_id) || allowed.any? { |id| Branch.same?(id, branch_id) }
  end

  private

  def default_branch
    return unless has_attribute?(:branch_id) && branch_id.nil?

    self.branch_id = Current.default_branch_id
  end

  # Only a branch the user is allowed into, and one still open, when the
  # document is made or moved.
  def branch_allowed
    return unless has_attribute?(:branch_id) && (new_record? || will_save_change_to_branch_id?)
    return if Current.allowed_branch_ids.nil?

    if !in_allowed_branch?
      errors.add(:branch_id, 'is not one of your branches')
    elsif branch_id.present? && !Branch.active.exists?(branch_id)
      errors.add(:branch_id, 'is closed')
    end
  end
end
