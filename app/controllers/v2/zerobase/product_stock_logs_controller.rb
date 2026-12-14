# frozen_string_literal: true

# Stock Logs (/product_stock_logs, under Products): every change to a
# product's stock, its Stock Detail rows' included — by how much, the stock
# before and after, who made it and what caused it. Raw items' changes have
# their own page, the Raw Material Stock Log under Production
# (StockLogsController, which overrides #stockable_scope). Read-only: the rows
# are written by ProductStockLog as stock changes (see StockLoggable and
# ProductStock), never from here.
#
# Filters are plain GET params rather than Ransack's q[...]: the product/item
# pair is an OR across two stockable types, and "System" (no user) and "No
# document" are NULL matches, none of which a single predicate expresses.
#   product_id            one product (item_id on the Raw Material Stock Log)
#   direction             in | out
#   cause                 a StockLogsHelper::STOCK_LOG_SOURCES key, or none
#   user_id               a user id, or system
#   from / to             the crm_date_range bounds ("YYYY-MM-DD HH:MM:SS")
class V2::Zerobase::ProductStockLogsController < ApplicationController
  before_action :check_access
  before_action :set_per_page_pagination
  before_action :set_basic_data
  before_action :send_raw_items_to_their_log, only: :index

  def index
    logs = filtered_logs

    @total_count = logs.count
    @in_count    = logs.stock_in.count
    @in_total    = logs.stock_in.sum(:quantity)
    @out_count   = logs.stock_out.count
    @out_total   = logs.stock_out.sum(:quantity).abs

    @stock_logs = logs.includes(:stockable, :source)
                      .order(created_at: :desc, id: :desc)
                      .page(params[:page]).per(@custom_pagination)

    @products  = Product.order(:title).pluck(:title, :id)
    @items     = Item.order(:title).pluck(:title, :id)
    # From the log rather than the users table, so someone since removed can
    # still be picked; user_name is what the row recorded at the time.
    @log_users = ProductStockLog.where.not(user_id: nil).group(:user_id)
                                .pluck(Arel.sql('MAX(user_name)'), :user_id)
                                .sort_by { |name, _| name.to_s.downcase }
  end

  private

  # A raw item's filter belongs to the Raw Material Stock Log now; older "View
  # all" links and bookmarks still bring it here.
  def send_raw_items_to_their_log
    return if params[:item_id].blank? || params[:product_id].present?

    redirect_to raw_materials_stock_logs_path(request.query_parameters)
  end

  def set_basic_data
    @table_name = 'product_stock_logs'
    @model_name = 'ProductStockLog'
  end

  def filtered_logs
    # From the user's sales / purchase history limit on (HistoryAccess): each
    # row is a document's stock movement.
    logs = within_history_rows(stockable_scope)
    logs = logs.stock_in  if params[:direction] == 'in'
    logs = logs.stock_out if params[:direction] == 'out'

    if params[:cause] == 'none'
      logs = logs.where(source_type: nil)
    elsif StockLogsHelper::STOCK_LOG_SOURCES.key?(params[:cause])
      logs = logs.where(source_type: params[:cause])
    end

    if params[:user_id] == 'system'
      logs = logs.where(user_id: nil)
    elsif params[:user_id].to_s.match?(/\A\d+\z/)
      logs = logs.where(user_id: params[:user_id])
    end

    from = time_param(:from, :beginning_of_day)
    to   = time_param(:to, :end_of_day)
    logs = logs.where(created_at: from..) if from
    logs = logs.where(created_at: ..to) if to
    logs
  end

  # Products only. StockLogsController (raw items) overrides this.
  def stockable_scope
    logs = ProductStockLog.where(stockable_type: 'Product')
    id = params[:product_id].to_s
    id.match?(/\A\d+\z/) ? logs.where(stockable_id: id) : logs
  end

  # A bare date (typed into the URL rather than set by the range control)
  # covers that whole day.
  def time_param(key, edge)
    value = params[key].presence or return
    time  = Time.zone.parse(value.to_s)
    time && value.to_s.length <= 10 ? time.public_send(edge) : time
  rescue ArgumentError
    nil
  end
end
