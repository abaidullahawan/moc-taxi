# frozen_string_literal: true

# On the read-only pages that add documents up -- reports, dashboards,
# summaries (BranchAccess.reads_in_branches) -- a user limited to some
# branches, or a navbar pick of one, sees only those branches' documents.
# Rather than narrowing each of the hundreds of queries those pages make, the
# models carrying a branch_id (document headers and their lines) read only
# Current.read_branch_ids while it is set: for the length of such a GET, and
# never while anything is saved, so stock, serials, return limits and party
# balances always see every branch.
module BranchReadScope
  extend ActiveSupport::Concern

  included do
    default_scope do
      ids = Current.read_branch_ids
      ids && column_names.include?('branch_id') ? where(branch_id: Branch.column_values(ids)) : all
    end
  end
end
