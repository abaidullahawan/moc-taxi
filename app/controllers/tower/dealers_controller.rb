class Tower::DealersController < ApplicationController
  before_action :check_access
  before_action :set_dealer, only: [:show, :edit, :update, :destroy]
  before_action :set_department_id, only: [:index, :new, :edit]

	include StaffCsvMethods
  include PdfCsvGeneralMethod
  include StaffsHelper

  # GET /dealers
  # GET /dealers.json
  def index
    @q = Staff.where(deleted: false, department_id: @department_id).ransack(params[:q])
    if @q.result.count > 0
      @q.sorts = ['name asc', 'department_id asc'] if @q.sorts.empty?
    end
    @staff_names = Staff.where(department_id: @department_id)
    @dealers = @q.result(distinct: true).page(params[:page]).per(50)
    download_dealers_csv_file if params[:submit_csv].present?
    download_dealers_pdf_file if params[:submit_pdf].present?
  end

  # GET /dealers/1
  # GET /dealers/1.json
  def show; end

  # GET /dealers/new
  def new
    @dealer = Staff.new
  end

  # GET /dealers/1/edit
  def edit; end

  # POST /dealers
  # POST /dealers.json
  def create
    @dealer = Staff.new(dealer_params)
    respond_to do |format|
      if @dealer.save!
        format.html { redirect_to tower_dealers_path, notice: 'Dealer was successfully created.' }
        format.json { render :show, status: :created, location: @dealer }
      else
        format.html { render :new }
        format.json { render json: @dealer.errors, status: :unprocessable_entity }
      end
    end
  end

  # PATCH/PUT /dealers/1
  # PATCH/PUT /dealers/1.json
  def update
    respond_to do |format|
      if @dealer.update!(dealer_params)
        format.html { redirect_to tower_dealers_path, notice: 'Dealer was successfully updated.' }
        format.json { render :show, status: :ok, location: @dealer }
      else
        format.html { render :edit }
        format.json { render json: @dealer.errors, status: :unprocessable_entity }
      end
    end
  end

  # DELETE /dealer/1
  # DELETE /dealer/1.json
  def destroy
    @dealer.destroy
    respond_to do |format|
      format.html { redirect_to tower_dealers_path, notice: 'Dealer was successfully Deleted.' }
      format.json { render :show, status: :ok, location: @dealer }
    end
  rescue ActiveRecord::InvalidForeignKey
    respond_to do |format|
      format.html { redirect_to tower_dealers_path, alert: "Dealer can't be Deleted." }
      format.json { render :show, status: :ok, location: @dealer }
    end
  end

  private
  # Use callbacks to share common setup or constraints between actions.
  def set_dealer
    @dealer = Staff.find(params[:id])
  end

  # Never trust parameters from the scary internet, only allow the white list through.
  def dealer_params
    params.require(:staff).permit(:code, :name, :father, :phone, :address, :cnic,:department_id, :education, :staff_type, :wage_debit, :balance)
  end

  def createCSV(csv_name,csv_data)
    request.format = 'csv'
    respond_to do |format|
    format.html
    format.csv { send_data csv_data, filename: "#{csv_name} - #{Date.today}.csv" }
    end
  end

  def download_dealers_csv_file
      @time = Time.zone.now
      @staffs = @q.result
      file_name = 'Dealers'
      set_top_data_for_csv
      header_for_csv = %w[Code Name State Phone Status]
      data_for_csv = get_data_for_dealers_details_csv
    generate_csv_extra_rows_top(@top_data, data_for_csv, header_for_csv,
                                "#{file_name}-Total-#{@dealers.count}-#{DateTime.now.strftime('%d-%m-%Y-%H-%M')}")
  end

  def set_top_data_for_csv
    heading_of = 'Dealer Details'
    @top_data = [
      ['--------------------------------------'],
      [heading_of],
      ['--------------------------------------'],
      ["Printing Date Time #{@time.strftime('%d')} / #{@time.strftime('%b')} / #{@time.strftime('%y')} / #{@time.strftime('at %I:%M%p')}"],
      ["Current User #{@current_user.name}"]
    ]
  end

  def download_dealers_pdf_file
    @sorted_data = []
    @file_name = 'Dealers'
    @pdf_html = false
    @pdf_file_path = 'tower/dealers/index.pdf.erb'
    @q.result.each do |d|
      data_for_pdf(d)
    end
    generate_pdf(@sorted_data.as_json, "#{@file_name}-Total-#{@sorted_data.count}-#{DateTime.now.strftime('%d-%m-%Y-%H-%M')}",
                 'pdf.html', 'A4', @pdf_html, @pdf_file_path)
  end


  def data_for_pdf(d)
    @sorted_data << {
                      code: d.code,
                      name: "#{d.name} #{d.father}",
                      phone: d.phone,
                      state: d.education,
                      status: d.staff_type
                    }
  end

  def set_department_id
    @department_id = @pos_setting.extra_settings&.dig("department_id")
  end
end
