class Current < ActiveSupport::CurrentAttributes
  attribute :user

  # Stock logging (ProductStockLog). request_origin / request_origin_id are the
  # screen that made a change ("controller_path#action") and the record id it
  # was acting on, set by ApplicationController#set_current_user. stock_source
  # and stock_batch are the document and pending rows of an open
  # ProductStockLog.attributing block.
  attribute :request_origin, :request_origin_id, :stock_source, :stock_batch

  # Branches (Branch, BranchStock). stock_branch_id is the branch stock
  # changes go to (BranchStock.within; nil = the main branch).
  # allowed_branch_ids are the branches the user may write to, branch_ids the
  # ones the request reads and default_branch_id the one a new document takes
  # (BranchAccess; nil = no limit, outside a request or with one branch).
  # branch_cache holds Branch's per-tenant lookups.
  attribute :stock_branch_id, :allowed_branch_ids, :branch_ids, :default_branch_id, :branch_cache
  # A note for the stock log rows written inside BranchStock.set!(note:).
  attribute :stock_note
  # The branches a read-only page (reports, dashboards) shows: every document
  # model with a branch reads only these while it is set (BranchReadScope).
  attribute :read_branch_ids
  # Sales / purchase history (HistoryLimits, HistoryAccess). history_floor is
  # the earliest time the signed-in user may see (nil = everything), set for
  # every request; read_history_floor is the same, set only for the length of
  # a GET of a page that reads within it: every document model reads only
  # documents dated from it while it is set (HistoryReadScope).
  attribute :history_floor, :read_history_floor
end
