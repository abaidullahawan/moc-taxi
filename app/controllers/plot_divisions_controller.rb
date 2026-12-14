class PlotDivisionsController < ApplicationController
  before_action :set_plot_division, only: %i[ show edit update destroy ]

  # GET /plot_divisions or /plot_divisions.json
  def index
    @q = PlotDivision.ransack(params[:q])
    if @q.result.count > 0
      @q.sorts = 'id asc' if @q.sorts.empty?
    end
    @plot_divisions = @q.result.page(params[:page])
    if params[:submit_pdf_staff_with].present?
      if @q.result.count > 0
        @q.sorts = 'id desc' if @q.sorts.empty?
      end
      @plot_divisions=@q.result
      print_pdf('Plot Division', 'pdf.html','A4')
    end
  end

  # GET /plot_divisions/1 or /plot_divisions/1.json
  def show
  end

  # GET /plot_divisions/new
  def new
    @customers = SysUser.all
    @order = OrderHeader.find_order(params[:plot_division_able_id], params[:plot_division_able_type])
    @plot_division = PlotDivision.new(plot_division_able_id: @order.id, plot_division_able_type: @order.class.name)
  end

  # GET /plot_divisions/1/edit
  def edit
    @customers = SysUser.all
    @order = OrderHeader.find_order(@plot_division.plot_division_able_id, @plot_division.plot_division_able_type)
  end

  # POST /plot_divisions or /plot_divisions.json
  def create
    @plot_division = PlotDivision.new(plot_division_params)

    respond_to do |format|
      if @plot_division.save
        format.html { redirect_to plot_division_url(@plot_division), notice: "Plot division was successfully created." }
        format.json { render :show, status: :created, location: @plot_division }
      else
        format.html { render :new, status: :unprocessable_entity }
        format.json { render json: @plot_division.errors, status: :unprocessable_entity }
      end
    end
  end

  # PATCH/PUT /plot_divisions/1 or /plot_divisions/1.json
  def update
    respond_to do |format|
      if @plot_division.update(plot_division_params)
        format.html { redirect_to plot_division_url(@plot_division), notice: "Plot division was successfully updated." }
        format.json { render :show, status: :ok, location: @plot_division }
      else
        format.html { render :edit, status: :unprocessable_entity }
        format.json { render json: @plot_division.errors, status: :unprocessable_entity }
      end
    end
  end

  # DELETE /plot_divisions/1 or /plot_divisions/1.json
  def destroy
    @plot_division.destroy

    respond_to do |format|
      format.html { redirect_to plot_divisions_url, notice: "Plot division was successfully destroyed." }
      format.json { head :no_content }
    end
  end

  private
    # Use callbacks to share common setup or constraints between actions.
    def set_plot_division
      @plot_division = PlotDivision.find(params[:id])
    end

    # Only allow a list of trusted parameters through.
    def plot_division_params
      params.require(:plot_division).permit(:owner_id, :first_owner_id, :first_owner_marla, :first_owner_sqft, :second_owner_id, :second_owner_marla, :second_owner_sqft, :comment, :division_type, :plot_division_able_id, :plot_division_able_type, :division_fee)
    end
end
