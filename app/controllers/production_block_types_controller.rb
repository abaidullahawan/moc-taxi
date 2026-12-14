class ProductionBlockTypesController < ApplicationController
  include PdfCsvGeneralMethod
	before_action :check_access
  before_action :set_production_block_type, only: [:show, :edit, :update, :destroy]

  # GET /production_block_types
  # GET /production_block_types.json
  def index
    @q = ProductionBlockType.ransack(params[:q])
    if @q.result.count > 0
      @q.sorts = 'id desc' if @q.sorts.empty?
    end
    if params[:q].present?
      @title = params[:q][:title_eq]
    end
    @production_block_types = @q.result(distinct: true).page(params[:page])
    download_pdf_for_production_block_type if params[:pdf]
    if params[:csv].present?
      request.format = 'csv'
      download_orders_csv_file
    end
    export_file if params[:export_data].present?
  end

  # GET /production_block_types/1
  # GET /production_block_types/1.json
  def show
    respond_to do |format|
      format.js
    end
  end

  # GET /production_block_types/new
  def new
    @production_block_type = ProductionBlockType.new
        respond_to do |format|
      format.js
    end
  end

  # GET /production_block_types/1/edit
  def edit
        respond_to do |format|
      format.js
    end
  end

  # POST /production_block_types
  # POST /production_block_types.json
  def create
    @production_block_type = ProductionBlockType.new(production_block_type_params)

    respond_to do |format|
      if @production_block_type.save
        format.js
        format.html { redirect_to production_block_types_url, notice: 'Production block type was successfully created.' }
        format.json { render :show, status: :created, location: @production_block_type }
      else
        format.html { render :new }
        format.json { render json: @production_block_type.errors, status: :unprocessable_entity }
      end
    end
  end

  # PATCH/PUT /production_block_types/1
  # PATCH/PUT /production_block_types/1.json
  def update
    respond_to do |format|
      if @production_block_type.update(production_block_type_params)
        format.html { redirect_to production_block_types_url, notice: 'Production block type was successfully updated.' }
        format.json { render :show, status: :ok, location: @production_block_type }
      else
        format.html { render :edit }
        format.json { render json: @production_block_type.errors, status: :unprocessable_entity }
      end
    end
  end

  # DELETE /production_block_types/1
  # DELETE /production_block_types/1.json
  def destroy
    @production_block_type.destroy
    respond_to do |format|
      # The row menu's Delete is a remote link, so the response has to be the
      # .js.erb that removes the row. Without this branch the request fell
      # through to the HTML redirect and the row stayed on screen until the
      # page was reloaded by hand.
      format.js
      format.html { redirect_to production_block_types_url, notice: 'Production Block Type was successfully Deleted.' }
      format.json { render :show, status: :ok, location: @production_block_type }
    end
  end

  def analytics
    type = params[:type]
    case type
    when 'weekly'
      date_limit = DateTime.current.all_week
    when 'monthly'
      date_limit = DateTime.current.all_month
    when 'yearly'
      date_limit = DateTime.current.all_year
    else
      date_limit = DateTime.current.all_day
    end

    if params[:q].present?
      params[:q][:created_at_gteq] = params[:q][:created_at_gteq].to_date.beginning_of_day if params[:q][:created_at_gteq].present?
      params[:q][:created_at_lteq] = params[:q][:created_at_lteq].to_date.end_of_day if params[:q][:created_at_lteq].present?
      @q = ProductionBlockType.ransack(params[:q])
    else
      @q = ProductionBlockType.where(created_at: date_limit).ransack(params[:q])
    end

    @pb_type_details = @q.result.group(:title).sum(:quantity)
    respond_to do |format|
      format.js
    end
  end

  private
    # Use callbacks to share common setup or constraints between actions.
    def set_production_block_type
      @production_block_type = ProductionBlockType.find(params[:id])
    end

    # Only allow a list of trusted parameters through.
    def production_block_type_params
      params.require(:production_block_type).permit(:title, :quantity, :status, :comment)
    end

    def download_pdf_for_production_block_type
      generate_pdf(@production_block_types, "Production-block-Type-Total-#{@production_block_types.count}-#{DateTime.now.strftime('%d-%m-%Y-%H-%M')}",
               'pdf.html', 'A4', false, 'production_block_types/index.pdf.erb')
    end

    def download_orders_csv_file

      headers = ['ID', 'Title', 'Quntity', 'Comment']
  
      rows = @q.result.map do |production_block_type|
        id = production_block_type.id
        title = production_block_type.title
        quantity = production_block_type.quantity
        comment = production_block_type.comment
        [id, title, quantity, comment ]
      end
  
      csv_data = CSV.generate(headers: true) do |csv|
        csv << headers
        rows.each { |row| csv << row }
      end
  
      filename = "Production-Block-type--#{Date.today}.csv"
      send_data csv_data, filename: filename, disposition: :attachment
    end
    def export_file
      export_data('ProductionBlockType')
    end
end
