class ParkingSitesController < ApplicationController
  before_action :set_parking_site, only: %i[ show edit update destroy ]

  # GET /parking_sites or /parking_sites.json
  def index
    @parking_sites = ParkingSite.all
  end

  # GET /parking_sites/1 or /parking_sites/1.json
  def show
  end

  # GET /parking_sites/new
  def new
    @parking_site = ParkingSite.new
  end

  # GET /parking_sites/1/edit
  def edit
  end

  # POST /parking_sites or /parking_sites.json
  def create
    @parking_site = ParkingSite.new(parking_site_params)

    respond_to do |format|
      if @parking_site.save
        format.html { redirect_to parking_site_url(@parking_site), notice: "Parking site was successfully created." }
        format.json { render :show, status: :created, location: @parking_site }
      else
        format.html { render :new, status: :unprocessable_entity }
        format.json { render json: @parking_site.errors, status: :unprocessable_entity }
      end
    end
  end

  # PATCH/PUT /parking_sites/1 or /parking_sites/1.json
  def update
    respond_to do |format|
      if @parking_site.update(parking_site_params)
        format.html { redirect_to parking_site_url(@parking_site), notice: "Parking site was successfully updated." }
        format.json { render :show, status: :ok, location: @parking_site }
      else
        format.html { render :edit, status: :unprocessable_entity }
        format.json { render json: @parking_site.errors, status: :unprocessable_entity }
      end
    end
  end

  # DELETE /parking_sites/1 or /parking_sites/1.json
  def destroy
    @parking_site.destroy

    respond_to do |format|
      format.html { redirect_to parking_sites_url, notice: "Parking site was successfully destroyed." }
      format.json { head :no_content }
    end
  end

  private
    # Use callbacks to share common setup or constraints between actions.
    def set_parking_site
      @parking_site = ParkingSite.find(params[:id])
    end

    # Only allow a list of trusted parameters through.
    def parking_site_params
      params.require(:parking_site).permit(:company, :status, :vehicle_no, :validity, :parking_level, :pass_start, :pass_end, :vehicle_1, :vehicle_2, :vehicle_3, :vehicle_4, :vehicle_5, :vehicle_6, :vehicle_7, :vehicle_8)
    end
end
