# frozen_string_literal: true

# Which branches (Branch) the signed-in user may use, and which the request
# reads. Developers, super admins and system operators may use every branch;
# so may anyone the users screen did not limit to some (BranchUser).
#
#   allowed_branch_ids  the branches the user may see and write to
#   current_branch_ids  the ones the request reads: the navbar's pick, or all
#                       the allowed ones
#   default_branch_id   the one a new document takes
#
# Copied into Current for the models (VoucherBranch). With fewer than two
# active branches there is no limit and nothing is set: every page stays as
# it was.
module BranchAccess
  extend ActiveSupport::Concern

  class_methods do
    # The read-only pages that add documents up (reports, dashboards): on a
    # GET they read only the branches the request reads (BranchReadScope).
    # They read within the user's sales / purchase history too
    # (HistoryAccess.reads_within_history).
    def reads_in_branches(**options)
      around_action :read_in_branches, **options, if: -> { request.get? || request.head? }
      reads_within_history(**options)
    end
  end

  included do
    before_action :set_branch_scope
    helper_method :branches_enabled?, :branch_choices, :allowed_branch_ids, :current_branch_ids,
                  :current_branch_choice, :default_branch_id, :all_branch_access?
  end

  private

  def branches_enabled?
    Branch.multiple?
  end

  # Whether +user+ may use every branch.
  def all_branch_access?(user = current_user)
    return true unless user

    user.developer? || user.super_admin? || BranchUser.branch_ids_for(user).empty?
  end

  # The active branches the user may use (ids).
  def allowed_branch_ids
    @allowed_branch_ids ||= begin
      ids = Branch.choices.map(&:id)
      all_branch_access? ? ids : ids & BranchUser.branch_ids_for(current_user)
    end
  end

  # The allowed branches, for pickers.
  def branch_choices
    Branch.choices.select { |branch| allowed_branch_ids.include?(branch.id) }
  end

  # The branch the navbar narrowed the pages to, if one.
  def current_branch_choice
    id = session[branch_session_key].presence&.to_i
    id if id && allowed_branch_ids.include?(id)
  end

  def current_branch_ids
    current_branch_choice ? [current_branch_choice] : allowed_branch_ids
  end

  def default_branch_id
    current_branch_choice || (allowed_branch_ids.include?(Branch.main_id) ? Branch.main_id : allowed_branch_ids.first)
  end

  def set_branch_scope
    Current.allowed_branch_ids = Current.branch_ids = Current.default_branch_id = nil
    return unless current_user && Branch.multiple?

    Current.allowed_branch_ids = allowed_branch_ids
    Current.branch_ids = current_branch_ids
    Current.default_branch_id = default_branch_id
  end

  # Narrows the documents read for the action, when the request reads only
  # some of the branches.
  def read_in_branches
    ids = Current.branch_ids
    Current.read_branch_ids = (ids unless BranchStock.all_branches?(ids))
    yield
  ensure
    Current.read_branch_ids = nil
  end

  # One pick per company: a user who switches company finds that company's.
  def branch_session_key
    "branch_#{RequestStore.store[:company_type]}"
  end

  # before_action, after the record is loaded: a document of a branch the user
  # is not allowed into is refused.
  def ensure_branch_access
    record = @model_object
    return if record.nil? || !record.respond_to?(:in_allowed_branch?) || record.in_allowed_branch?

    refuse_branch_access
  end

  def refuse_branch_access
    message = 'That belongs to a branch you are not allowed into.'
    respond_to do |format|
      format.html { redirect_back fallback_location: dashboard_path, alert: message }
      format.json { render json: { error: message }, status: :forbidden }
      format.any { head :forbidden }
    end
  end
end
