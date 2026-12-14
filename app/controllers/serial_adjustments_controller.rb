# frozen_string_literal: true

# Serial stock-take (/serial_adjustments): makes a product's serials in stock
# the units on its shelf without touching the stock figure (SerialStockTake;
# what it saves is a SerialAdjustment):
#
#   index       the products tracked by serial whose serials in stock are not
#               their stock, and the stock-takes saved
#   new         one product: its serials in stock and a box for the shelf
#               scan; Check shows what saving would do
#   create      Check again, or save
#   show        one stock-take: kept, put on sales, written off, added
#   destroy     undoes a stock-take
#   zero_stock  every listed product whose stock is 0 and whose shelf is
#               empty: all its serials in stock leave
#
# Answers to the Product warranties permission (ApplicationController#check_access);
# saving needs its create right, undoing its delete right.
class SerialAdjustmentsController < ApplicationController
  before_action :check_access
  before_action :require_table
  before_action -> { refuse('You are not allowed to save a stock-take.') unless check_can_create(@module_permission) },
                only: %i[create zero_stock]
  before_action -> { refuse('You are not allowed to undo a stock-take.') unless check_can_delete(@module_permission) },
                only: :destroy
  before_action :set_product, only: %i[new create]

  # Stock-takes listed on the index, newest first.
  RECENT = 50

  def index
    @rows = SerialStockTake.mismatched
    @zero = @rows.select { |row| zero_stock?(row) }
    batches = SerialAdjustment.with_deleted.order(created_at: :desc).limit(RECENT * 2).pluck(:batch).uniq.first(RECENT)
    @recent = SerialAdjustment.with_deleted.where(batch: batches).includes(:product, :product_warranties)
                              .group_by(&:batch).values.sort_by { |list| -list.first.created_at.to_f }
  end

  def new
    @scanned = ''
    @fill_sales = true
    @short_sales = SerialStockTake.short_sales([@product.id])
  end

  def create
    @scanned = params[:scanned].to_s
    @fill_sales = params[:fill_sales] == '1'
    @note = params[:note].to_s
    @short_sales = SerialStockTake.short_sales([@product.id])
    if params[:check].present?
      @plan = SerialStockTake.plan(@product, @scanned, fill_sales: @fill_sales)
      return render :new
    end

    batch = SerialStockTake.apply!(@product, @scanned, user_name: user_label, user_id: current_user&.id, note: @note,
                                                       fill_sales: @fill_sales, accept_gap: params[:accept_gap] == '1')
    redirect_to serial_adjustment_path(SerialAdjustment.in_batch(batch).order(:id).first),
                notice: "Stock-take saved: #{@product.title} now has as many serials in stock as on the shelf."
  rescue SerialStockTake::Refused => e
    @plan = SerialStockTake.plan(@product, @scanned, fill_sales: @fill_sales)
    flash.now[:alert] = e.message
    render :new, status: :unprocessable_entity
  end

  def show
    @adjustment = SerialAdjustment.with_deleted.find(params[:id])
    @batch = SerialAdjustment.with_deleted.in_batch(@adjustment.batch).includes(:product_warranties).order(:id).to_a
    @product = @adjustment.product
    @sales = Sale.unscoped.where(id: @batch.flat_map(&:filled_list).map { |fill| fill['sale_id'] }).index_by(&:id)
  end

  def destroy
    adjustment = SerialAdjustment.find(params[:id])
    SerialStockTake.undo!(adjustment.batch)
    redirect_to serial_adjustments_path, notice: "Stock-take of #{adjustment.product&.title} undone."
  rescue SerialStockTake::Refused => e
    redirect_to serial_adjustment_path(params[:id]), alert: "Not undone — #{e.message}"
  end

  def zero_stock
    unless params[:confirm] == '1'
      return redirect_to(serial_adjustments_path, alert: 'Tick that the shelves of these products are empty first.')
    end

    done = []
    refused = []
    SerialStockTake.mismatched.select { |row| zero_stock?(row) }.each do |row|
      SerialStockTake.apply!(row[:product], '', user_name: user_label, user_id: current_user&.id,
                                                note: 'Stock 0, shelf empty (all at once)')
      done << row
    rescue SerialStockTake::Refused => e
      refused << "#{row[:product].title}: #{e.message}"
    end
    serials = done.sum { |row| row[:in_stock] }
    notice = "#{done.size} #{'product'.pluralize(done.size)} done: #{serials} #{'serial'.pluralize(serials)} out of stock."
    redirect_to serial_adjustments_path, notice: notice, alert: (refused.join(' ') if refused.any?)
  end

  private

  def set_product
    @product = Product.find_by(id: params[:product_id])
    return redirect_to(serial_adjustments_path, alert: 'Pick a product from the list.') unless @product
    return if @product.with_serial

    redirect_to serial_adjustments_path, alert: "#{@product.title} is not tracked by serial."
  end

  # A tenant not migrated yet has no table to save to.
  def require_table
    return if SerialAdjustment.table_exists?

    redirect_to product_warranties_path, alert: 'The serial stock-take is not set up on this database yet.'
  end

  def zero_stock?(row)
    row[:stock].abs < ProductStockMovement::EPSILON && row[:in_stock].positive?
  end

  def user_label
    current_user.try(:user_name).presence || current_user.try(:email)
  end

  def refuse(message)
    redirect_to serial_adjustments_path, alert: message
  end
end
