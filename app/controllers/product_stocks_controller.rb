class ProductStocksController < ApplicationController
  include PdfCsvGeneralMethod
  include ProductStocksHelper
  before_action :set_product_stock, only: [:show, :edit, :update, :destroy]
  before_action :check_access
  # GET /product_stocks
  # GET /product_stocks.json
  def index
    @products=Product.all
    @q = ProductStock.includes(:product).ransack(params[:q])
    if @q.result.count > 0
      @q.sorts = 'created_at desc' if @q.sorts.empty?
    end
    if params[:q].present?
      @title = params[:q][:product_title_cont]
      @start_date = params[:q][:created_at_gteq] if params[:q][:created_at_gteq].present?
      @end_date = params[:q][:created_at_lteq] if params[:q][:created_at_lteq].present?
      params[:q][:created_at_lteq] = params[:q][:created_at_lteq].to_date.end_of_day if params[:q][:created_at_lteq].present?
    end
    @product_stocks = @q.result(distinct: true).page(params[:page])
    @product_stock = @q.result(distinct: true)
    @in_stock = @product_stock.sum(:in_stock)
    @out_stock = @product_stock.sum(:out_stock)
    @stock = @product_stock.sum(:stock)

    download_product_stocks_pdf_file if params[:pdf].present?
    download_product_stocks_csv_file if params[:csv].present?
  end

  # GET /product_stocks/1
  # GET /product_stocks/1.json
  def show
  end

  # GET /product_stocks/new
  def new
    @products = Product.all
    @product_stock = ProductStock.new
  end

  # GET /product_stocks/1/edit
  def edit
    @products=Product.all
  end

  # POST /product_stocks
  # POST /product_stocks.json
  def create
    @product_stock = ProductStock.new(product_stock_params)

    respond_to do |format|
      if @product_stock.save
        format.html { redirect_to product_stocks_path, notice: 'Product stock was successfully created.' }
        format.json { render :show, status: :created, location: @product_stock }
      else
        @products=Product.all
        format.html { render :new }
        format.json { render json: @product_stock.errors, status: :unprocessable_entity }
      end
    end
  end

  # PATCH/PUT /product_stocks/1
  # PATCH/PUT /product_stocks/1.json
  def update
    respond_to do |format|
      if @product_stock.update(product_stock_params)
        format.html { redirect_to product_stocks_path, notice: 'Product stock was successfully updated.' }
        format.json { render :show, status: :ok, location: @product_stock }
      else
        @products=Product.all
        format.html { render :edit }
        format.json { render json: @product_stock.errors, status: :unprocessable_entity }
      end
    end
  end

  # DELETE /product_stocks/1
  # DELETE /product_stocks/1.json
  def destroy
    @product_stock.destroy
    respond_to do |format|
      format.html { redirect_to product_stocks_url, notice: 'Product stock was successfully destroyed.' }
      format.json { head :no_content }
    end
  end
  def view_history
    @start_date = Date.today.beginning_of_month
    @end_date = Date.today.end_of_month
    if params[:q].present?
      @start_date = params[:q][:created_at_gteq] if params[:q][:created_at_gteq].present?
      @end_date = params[:q][:created_at_lteq] if params[:q][:created_at_lteq].present?
      @item_id = params[:q][:item_id_eq] if params[:q][:item_id_eq].present?
      if params[:q][:created_at_lteq].present?
        params[:q][:created_at_lteq] =
          params[:q][:created_at_lteq].to_date.end_of_day
      end
    end
    @event = %w[create update destroy]
    @q = PaperTrail::Version.where(item_type: 'ProductStock').order('created_at desc').ransack(params[:q])
    @product_stock_logs = @q.result.page(params[:page])
    @products = Product.all.pluck(:id, :title).to_h
    respond_to do |format|
      format.js
    end
  end

  private
    # Use callbacks to share common setup or constraints between actions.
    def set_product_stock
      @product_stock = ProductStock.find(params[:id])
    end

    def download_product_stocks_pdf_file
      @stocks = @q.result.limit(10000)
      sorted_data
      generate_pdf(@sorted_data.as_json, "Product-Stock-Total-#{@stocks.count}-#{DateTime.now.strftime('%d-%m-%Y-%H-%M')}",
                   'pdf.html', 'A4', false, 'product_stocks/index.pdf.erb')
    end

    def download_product_stocks_csv_file
      @stocks = @q.result
      header_for_csv = %w[ID In_Stock Out_Stock Stock Cost_Price Sale_Price Date]
      data_for_csv = get_data_for_product_stocks_csv
      generate_csv(data_for_csv, header_for_csv, 'ProductStocks')
    end

    # Only allow a list of trusted parameters through.
    def product_stock_params
      params.require(:product_stock).permit(:product_id, :in_stock, :out_stock, :stock)
    end
end
