class ProductionsController < ApplicationController
  include PdfCsvGeneralMethod
  before_action :set_production, only: [:show, :edit, :update, :destroy]
  before_action :check_access
  # GET /productions
  # GET /productions.json
  def index
    @q = Production.ransack(params[:q])
    if @q.result.count > 0
      @q.sorts = 'id asc' if @q.sorts.empty?
    end
    if params[:q].present?
      @title = params[:q][:title_eq]
    end
    @productions = @q.result(distinct: true).page(params[:page])
    # Each listed formula's materials, from its rows: productions.cost_price is
    # decimal(10) with no scale (rounded to a whole number), and older
    # formulas saved it without the operation cost. production_id => total.
    @materials_cost = Material.where(production_id: @productions.map(&:id)).group(:production_id).sum(:total_cost_price)
    download_pdf_for_production if params[:pdf]
    if params[:production].present?
      request.format = 'csv'
      download_orders_csv_file
    end
    export_file if params[:export_data].present?

  end

  # GET /productions/1
  # GET /productions/1.json
  def show
    @items=Item.all
    @products=Product.all
    # For "Book production": a daily run is the daily_productions module's.
    @daily_production_permission = module_permission_for('daily_productions')
  end

  # GET /productions/new
  # GET /productions/new?duplicate_of=:id -- the form filled from that formula
  # (Duplicate on the list and the formula's page), saved only on Save.
  def new
    @duplicate_source = Production.find_by(id: params[:duplicate_of]) if params[:duplicate_of].present?
    @production = @duplicate_source ? duplicate_formula(@duplicate_source) : Production.new
    @items=Item.all
    @products=Product.all
  end

  # GET /productions/1/edit
  def edit
    @items=Item.all
    @products=Product.all
  end

  # POST /productions
  # POST /productions.json
  def create
    @production = Production.new(production_params)

    respond_to do |format|
      if @production.save!
        format.html { redirect_to productions_url, notice: 'Production was successfully created.' }
        format.json { render :show, status: :created, location: @production }
      else
        format.html { render :new }
        format.json { render json: @production.errors, status: :unprocessable_entity }
      end
    end
  end

  # PATCH/PUT /productions/1
  # PATCH/PUT /productions/1.json
  def update
    respond_to do |format|
      if @production.update(production_params)
        format.html { redirect_to productions_url, notice: 'Production was successfully updated.' }
        format.json { render :show, status: :ok, location: @production }
      else
        format.html { render :edit }
        format.json { render json: @production.errors, status: :unprocessable_entity }
      end
    end
  end

  # DELETE /productions/1
  # DELETE /productions/1.json
  def destroy
    @production.destroy
    respond_to do |format|
      format.html { redirect_to productions_url, notice: 'Production was successfully destroyed.' }
      format.json { render :show, status: :ok, location: @production }
      # format.js   { render :layout => false }
    end
  end

  private
    # Use callbacks to share common setup or constraints between actions.
    def set_production
      @production = Production.find(params[:id])
    end

    MATERIAL_COPY_FIELDS = %w[item_id product_id quantity cost_price total_cost_price
                              sale_price total_sale_price comment status].freeze

    # A new, unsaved formula with source's prices and its materials as new
    # rows. The product is left to choose: a copy is the start of another
    # dish's formula ("Half" from "Full"), and the field is required, so it
    # cannot be saved against the same product by accident.
    def duplicate_formula(source)
      copy = Production.new(source.attributes.slice('operation_cost', 'cost_price', 'sale_price', 'comment', 'status'))
      source.materials.order(:id).each do |material|
        copy.materials.build(material.attributes.slice(*MATERIAL_COPY_FIELDS))
      end
      copy
    end

    def download_pdf_for_production
      generate_pdf(@productions, "Production-Total-#{@productions.count}-#{DateTime.now.strftime('%d-%m-%Y-%H-%M')}",
               'pdf.html', 'A4', false, 'productions/index.pdf.erb')
    end

      
    def download_orders_csv_file

      headers = ['Product', 'OperactionCost', 'Cost_price', 'Sale_price', 'Comment']
  
      rows = @q.result.map do |production|
        title = production.product&.title,production.product&.product_category&.title
        op_cost = production.operation_cost.to_f
        sale_cost = production.operation_cost.to_f
        cost_price = production.cost_price.to_f
        sale_price = production.sale_price.to_f
        comment = production.comment
        [title, op_cost, sale_cost, cost_price, sale_price, comment ]
      end
  
      csv_data = CSV.generate(headers: true) do |csv|
        csv << headers
        rows.each { |row| csv << row }
      end
  
      filename = "Production--#{Date.today}.csv"
      send_data csv_data, filename: filename, disposition: :attachment
    end

    # Never trust parameters from the scary internet, only allow the white list through.
    def production_params
      params.require(:production).permit(:product_id, :operation_cost, :cost_price, :sale_price, :comment, :status,
      :materials_attributes => [:id,:production_id,:item_id,:product_id,:cost_price,:total_cost_price,:sale_price,:total_sale_price,:quantity,:comment,:status,:_destroy])
    end
    def export_file
      export_data('Production')
    end
end
