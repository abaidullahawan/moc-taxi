# frozen_string_literal: true

# Branches (/branches): the places stock is held and documents are made, and
# which users may use each (Branch, BranchUser).
#
#   index       every branch, its users and what it holds; archived ones below
#   show        one branch: the products and raw items it holds and their
#               worth, its users, the transfers in and out of it and the
#               documents made in it
#   new/create, edit/update
#   destroy     archives a branch, once it holds no stock
#   restore     brings an archived one back
#   switch      the navbar's branch pick, for every user (no permission)
#
# The first branch is the main one: it holds whatever stock no other branch
# does, and cannot be archived or closed. Answers to the Branches permission.
class BranchesController < ApplicationController
  # A branch's sales / purchase figures read only the user's history (HistoryAccess).
  reads_within_history only: :show
  before_action :check_access, except: :switch
  before_action :require_table
  before_action -> { refuse('You are not allowed to add branches.') unless check_can_create(@module_permission) },
                only: %i[new create]
  before_action -> { refuse('You are not allowed to change branches.') unless check_can_update(@module_permission) },
                only: %i[edit update restore]
  before_action -> { refuse('You are not allowed to archive branches.') unless check_can_delete(@module_permission) },
                only: :destroy
  before_action :set_branch, only: %i[edit update destroy]

  def index
    Branch.ensure_main!
    @branches = Branch.ordered.to_a.sort_by { |branch| branch.main? ? 0 : 1 }
    @archived = Branch.only_deleted.order(:title)
    @users = User.where(id: BranchUser.where(branch_id: @branches.map(&:id)).select(:user_id).distinct.pluck(:user_id))
                 .index_by(&:id)
    @branch_user_ids = BranchUser.where(branch_id: @branches.map(&:id)).pluck(:branch_id, :user_id)
                                 .group_by(&:first).transform_values { |pairs| pairs.map(&:last) }
    @stock_counts = BranchStock.where(branch_id: @branches.map(&:id)).where.not(quantity: 0)
                               .group(:branch_id).count
  end

  # The documents the page counts, as [label, model, list]: list is the route
  # of their list, which filters by q[branch_key_eq].
  BRANCH_DOCUMENTS = [
    ['Sales', 'Sale', :taxi_sale_invoices_index_path],
    ['Sale returns', 'SaleReturn', :flattened_sale_returns_path],
    ['Purchases', 'Purchase', :flattened_purchases_path],
    ['Purchase returns', 'PurchaseReturn', :flattened_purchase_returns_path],
    ['Sale orders', 'SaleOrder', :orders_sale_list],
    ['Purchase orders', 'PurchaseOrder', :orders_purchase_list]
  ].freeze
  BRANCH_PRODUCTS_PER_PAGE = 50
  BRANCH_RECENT_TRANSFERS = 10

  # An archived branch too: what it held and made stays readable. A user
  # limited to some branches sees only theirs.
  def show
    @branch = Branch.with_deleted.find(params[:id])
    return refuse_branch_access unless branch_viewable?(@branch)

    ids = [@branch.id]
    @search = params[:search].to_s.strip

    held = Product.not_zero_stock(ids)
    @stock_totals = branch_stock_totals(held, ids)
    listed = held
    if @search.present?
      term = "%#{Product.sanitize_sql_like(@search)}%"
      listed = listed.where('products.title LIKE :t OR products.code LIKE :t', t: term)
    end
    @products = listed.with_branch_stock(ids).includes(:product_category)
                      .reorder(:title, :id).page(params[:page]).per(BRANCH_PRODUCTS_PER_PAGE)

    @items = Item.where("ABS(#{BranchStock.stock_sql(Item, ids)}) >= ?", ProductStockMovement::EPSILON)
                 .with_branch_stock(ids).reorder(:title, :id).to_a
    @users = User.where(id: @branch.user_ids).order(:name).to_a
    load_branch_transfers(ids)
    @documents = branch_documents(ids)
  end

  def new
    @branch = Branch.new(active: true)
  end

  def create
    Branch.ensure_main!
    @branch = Branch.new(branch_params.merge(created_by_id: current_user&.id))
    if save_with_users(@branch)
      redirect_to branches_path, notice: "Branch #{@branch.title} added."
    else
      render :new, status: :unprocessable_entity
    end
  end

  def edit; end

  def update
    @branch.assign_attributes(branch_params)
    if save_with_users(@branch)
      redirect_to branches_path, notice: "Branch #{@branch.title} saved."
    else
      render :edit, status: :unprocessable_entity
    end
  end

  def destroy
    if @branch.destroy
      redirect_to branches_path, notice: "Branch #{@branch.title} archived."
    else
      redirect_to branches_path, alert: @branch.errors.full_messages.to_sentence
    end
  end

  def restore
    branch = Branch.only_deleted.find(params[:id])
    branch.restore
    redirect_to branches_path, notice: "Branch #{branch.title} restored."
  end

  # PATCH /branches/switch: narrows the pages to one of the user's branches
  # ("" = all of them).
  def switch
    id = params[:branch_id].presence&.to_i
    session[branch_session_key] = (id if id && allowed_branch_ids.include?(id))
    redirect_back fallback_location: dashboard_path
  end

  private

  def set_branch
    @branch = Branch.find(params[:id])
  end

  # Whether the user may open +branch+'s page: every branch for a user of
  # all of them, else only the ones they are allowed into.
  def branch_viewable?(branch)
    all_branch_access? || allowed_branch_ids.include?(branch.id)
  end
  helper_method :branch_viewable?

  # What +held+ (the products with stock in +ids+) add up to: how many, how
  # much, and its worth at cost and at sale, each row's as the products list
  # works it out (Product.stock_value).
  def branch_stock_totals(held, ids)
    rows = held.pluck(Arel.sql(BranchStock.stock_sql(Product, ids)), :cost, :sale)
    {
      products: rows.size,
      stock: rows.sum { |stock, _, _| stock.to_f }.round(2),
      cost: rows.sum { |stock, cost, _| Product.stock_value(stock, cost) }.round(2),
      sale: rows.sum { |stock, _, sale| Product.stock_value(stock, sale) }.round(2)
    }
  end

  # The newest transfers in or out of the branch, and how many each way.
  def load_branch_transfers(ids)
    @transfers = []
    @transfer_counts = { in: 0, out: 0 }
    return unless StockTransfer.connection.schema_cache.data_source_exists?(StockTransfer.table_name)

    values = Branch.column_values(ids)
    @transfers = StockTransfer.in_branches(ids).includes(:from_branch, :to_branch, stock_transfer_items: %i[product item])
                              .order(created_at: :desc, id: :desc).limit(BRANCH_RECENT_TRANSFERS).to_a
    @transfer_counts = { in: StockTransfer.where(to_branch_id: values).count,
                         out: StockTransfer.where(from_branch_id: values).count }
  end

  # One row per document type made in the branch: this month's and every
  # one's count and bill total. The bill's created_at is its Voucher date.
  # A tenant whose table has no branch_id has every document in the main
  # branch.
  def branch_documents(ids)
    month = Time.zone.now.all_month
    BRANCH_DOCUMENTS.filter_map do |label, model_name, list|
      model = model_name.constantize
      next unless model.connection.schema_cache.data_source_exists?(model.table_name)

      scope = if model.branch_column? then model.in_branches(ids)
              elsif @branch.main? then model.all
              else model.none
              end
      figures = ->(rel) { rel.pick(Arel.sql('COUNT(*)'), Arel.sql('COALESCE(SUM(total_bill), 0)')) || [0, 0] }
      month_count, month_total = figures.call(scope.where(created_at: month))
      all_count, all_total = figures.call(scope)
      { label: label, list: list, month_count: month_count.to_i, month_total: month_total.to_f,
        all_count: all_count.to_i, all_total: all_total.to_f }
    end
  end

  # The list of +row+'s documents in +branch+, filtered to it; nil when the
  # user cannot read that branch's documents there.
  def branch_document_path(row, branch)
    return unless allowed_branch_ids.include?(branch.id)

    opts = { q: { branch_key_eq: branch.id } }
    case row[:list]
    when :orders_sale_list then helpers.orders_list_path(sale: true, **opts)
    when :orders_purchase_list then helpers.orders_list_path(sale: false, **opts)
    else public_send(row[:list], **opts)
    end
  end
  helper_method :branch_document_path

  # The products list read for +branch+ (its Branch filter); nil when the user
  # may not read that branch there.
  def branch_products_path(branch)
    return unless allowed_branch_ids.include?(branch.id)

    flattened_products_path(**(branches_enabled? ? { branch_id: branch.id } : {}))
  end
  helper_method :branch_products_path

  def branch_params
    params.require(:branch).permit(:title, :code, :address, :phone, :comment, :active, :position)
  end

  # The users ticked on the form are the ones limited to this branch (among
  # others they may be ticked on); a user ticked on no branch may use all.
  def save_with_users(branch)
    Branch.transaction do
      branch.save!
      sync_branch_users(branch) if params[:branch].key?(:user_ids)
    end
    true
  rescue ActiveRecord::RecordInvalid
    false
  end

  def sync_branch_users(branch)
    wanted = Array(params[:branch][:user_ids]).compact_blank.map(&:to_i) & branch_user_choices.map(&:id)
    branch.branch_users.where.not(user_id: wanted).delete_all
    (wanted - branch.user_ids).each { |user_id| branch.branch_users.create!(user_id: user_id) }
  end

  # The company's users who can be limited to branches: not the ones who
  # always see every branch.
  def branch_user_choices
    @branch_user_choices ||= User.where(id: current_user.company_member_ids).order(:name).reject do |user|
      user.developer? || user.super_admin?
    end
  end
  helper_method :branch_user_choices

  # A tenant not migrated yet has no table to save to.
  def require_table
    return if Branch.available?

    redirect_to dashboard_path, alert: 'Branches are not set up on this database yet.'
  end

  def refuse(message)
    redirect_to branches_path, alert: message
  end
end
