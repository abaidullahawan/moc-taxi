# Daily Production: one run of a production formula per record. The formula
# fixes the raw-material estimate; the form takes what was actually used.
# Its own permission module, daily_productions (User::PERMISSION_MODULES).
class DailyProductionsController < ApplicationController
  before_action :check_access
  before_action :set_daily_production, only: %i[show edit update destroy]
  before_action :load_formulas, only: %i[new create edit update]

  def index
    @q = DailyProduction.in_branches(Current.branch_ids).ransack(params[:q])
    @q.sorts = ['date desc', 'id desc'] if @q.sorts.empty?
    @daily_productions = @q.result.includes(product: :product_category).page(params[:page])
    # Every matching run, not just this page: [quantity, estimated, actual, operation, total].
    @totals = @q.result.reorder(nil).pick(
      Arel.sql('SUM(daily_productions.quantity), SUM(daily_productions.estimated_cost), ' \
               'SUM(daily_productions.actual_cost), SUM(daily_productions.operation_cost), ' \
               'SUM(daily_productions.total_cost)')
    )
    @formula_options = Production.includes(:product).order(:id).map { |formula| [formula_label(formula), formula.id] }
  end

  def show
    @rows = @daily_production.daily_production_materials.includes(:item, :product).to_a
    # Every stock movement this run made: its Production voucher's (taken on
    # save, adjusted on edit), and any it made itself before it had one.
    logs = ProductStockLog.where(source_type: 'DailyProduction', source_id: @daily_production.id)
    if @daily_production.settlement_id
      logs = logs.or(ProductStockLog.where(source_type: 'Settlement', source_id: @daily_production.settlement_id))
    end
    @stock_logs = logs.includes(:stockable).order(:id).to_a
  end

  def new
    @daily_production = DailyProduction.new(date: Date.current, quantity: 1,
                                            production_id: params[:production_id])
    # A formula passed in (from its page) opens with its rows loaded.
    @daily_production.apply_formula
  end

  def edit; end

  def create
    @daily_production = DailyProduction.new(daily_production_params)

    if @daily_production.save
      redirect_to daily_production_path(@daily_production), notice: 'Daily production was successfully created.'
    else
      render :new, status: :unprocessable_entity
    end
  end

  def update
    if @daily_production.update(daily_production_params)
      redirect_to daily_production_path(@daily_production), notice: 'Daily production was successfully updated.'
    else
      render :edit, status: :unprocessable_entity
    end
  end

  def destroy
    @daily_production.destroy
    respond_to do |format|
      format.html { redirect_to daily_productions_path, notice: 'Daily production was successfully deleted.' }
      format.js
    end
  end

  private

  def set_daily_production
    @daily_production = DailyProduction.find(params[:id])
    refuse_branch_access unless @daily_production.in_allowed_branch?
  end

  # Every formula, with the rows each would load (the form swaps them in when
  # the formula changes, without a round trip).
  def load_formulas
    @formulas = Production.includes(:product).order(:id).to_a
  end

  def formula_label(formula)
    formula.product&.title.presence || "Formula ##{formula.id}"
  end
  helper_method :formula_label

  def daily_production_params
    params.require(:daily_production).permit(:production_id, :branch_id, :date, :quantity, :comment, actual_quantities: {})
  end
end
