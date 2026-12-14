class Oilstation::RemarksController < ApplicationController
  before_action :set_remark, only: %i[ show edit update destroy ]

  # GET /remarks or /remarks.json
  def index
    @q = Remark.ransack(params[:q])
    if @q.result.count > 0
      @q.sorts = 'id desc' if @q.sorts.empty?
    end
    @remarks = @q.result.page(params[:page])
  end

  # GET /remarks/1 or /remarks/1.json
  def show
    return unless params[:pdf].present?
    print_pdf('total_expense', 'pdf_plan.html', 'A4')
  end

  # GET /remarks/new
  def new
    @remark = Remark.new
  end

  # GET /remarks/1/edit
  def edit
  end

  # POST /remarks or /remarks.json
  def create    

    @remark = Remark.new(remark_params)
    @remark.remarkable_type = 'PosSetting'
    @remark.remarkable_id = PosSetting.last.id
    @remark.extra_data = params[:remark]
    @remark.message = params[:remarks]
    respond_to do |format|
      if @remark.save
        format.html { redirect_to taxi_remarks_path, notice: "Remark was successfully created." }
        format.json { render :show, status: :created, location: @remark }
      else
        format.html { render :new, status: :unprocessable_entity }
        format.json { render json: @remark.errors, status: :unprocessable_entity }
      end
    end
  end

  # PATCH/PUT /remarks/1 or /remarks/1.json
  def update
    respond_to do |format|
      if @remark.update(remark_params)
        @remark.extra_data = params[:remark]
        @remark.message = params[:remarks]
        @remark.save!
        format.html { redirect_to taxi_remarks_path, notice: "Remark was successfully updated." }
        format.json { render :show, status: :ok, location: @remark }
      else
        format.html { render :edit, status: :unprocessable_entity }
        format.json { render json: @remark.errors, status: :unprocessable_entity }
      end
    end
  end

  # DELETE /remarks/1 or /remarks/1.json
  def destroy
    @remark.destroy

    respond_to do |format|
      format.html { redirect_to taxi_remarks_url, notice: "Remark was successfully destroyed." }
      format.json { head :no_content }
    end
  end

  private
    # Use callbacks to share common setup or constraints between actions.
    def set_remark
      @remark = Remark.find(params[:id])
    end

    # Only allow a list of trusted parameters through.
    def remark_params
      params.require(:remark).permit(:user, :from_phone, :from_cnic, :body, :message, :comment, :remark_type, :remarkable_id, :remarkable_type,:created_at)
    end
end
