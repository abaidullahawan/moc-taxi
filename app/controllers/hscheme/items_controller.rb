class Hscheme::ItemsController < ApplicationController
  include ItemsHelper
  include PdfCsvGeneralMethod
  before_action :check_access
  before_action :set_item, only: [:show, :edit, :update, :destroy]
  require 'csv'

  # GET /items
  # GET /items.json
  def index
    @product_categories = ProductCategory.where(group: "Item").pluck(:id, :title, :code)
    @product_sub_categories = ProductSubCategory.where(group: "Item").pluck(:id, :title, :code)
    @product_groups = ProductGroup.where(group: "Item").pluck(:id, :title, :code)
    @item_types = ItemType.where(group: "Item").pluck(:id, :title, :code)

    @q = Item.ransack(params[:q])
    if @q.result.count > 0
      @q.sorts = 'id asc' if @q.sorts.empty?
    end
    if params[:q].present?
      @title = params[:q][:title_or_code_cont]
      @code = params[:q][:code_eq]
    end
    @items = @q.result(distinct: true).page(params[:page])
    if params[:submit_pdf_staff_with].present?
      if @q.result.count > 0
        @q.sorts = 'created_at desc' if @q.sorts.empty?
      end
      @items=@q.result(distinct: true)
      print_pdf('Raw Material List', 'pdf.html','A4')
    end
    total_count_for_index
    
    if params[:csv].present?
      request.format = 'csv'
      download_orders_csv_file
    end
    export_file if params[:export_data].present?
  end

  # GET /items/1
  # GET /items/1.json
  def show
  end

  # GET /items/new
  def new
    @item = Item.new
    @item_types=ItemType.where(group: "Item")
    @product_categories=ProductCategory.where(group: "Item")
    @product_sub_categories=ProductSubCategory.where(group: "Item")
    @product_groups=ProductGroup.where(group: "Item")
  end

  # GET /items/1/edit
  def edit
    @item_types=ItemType.where(group: "Item")
    @item_types=ItemType.where(group: "Item")
    @product_categories=ProductCategory.where(group: "Item")
    @product_sub_categories=ProductSubCategory.where(group: "Item")
    @product_groups=ProductGroup.where(group: "Item")
  end

  # POST /items
  # POST /items.json
  def create
    @item = Item.new(item_params)
    @item_types=ItemType.where(group: "Item")
    @product_categories=ProductCategory.where(group: "Item")
    @product_sub_categories=ProductSubCategory.where(group: "Item")
    @product_groups=ProductGroup.where(group: "Item")

    respond_to do |format|
      if @item.save
        format.js
        format.html { redirect_to hscheme_items_url, notice: 'Item was successfully created.' }
        format.json { render :show, status: :created, location: @item }
      else
        format.html { render :new }
        format.json { render json: @item.errors, status: :unprocessable_entity }
      end
    end
  end

  # PATCH/PUT /items/1
  # PATCH/PUT /items/1.json
  def update
    @item_types=ItemType.where(group: "Item")
    @product_categories=ProductCategory.where(group: "Item")
    @product_sub_categories=ProductSubCategory.where(group: "Item")
    @product_groups=ProductGroup.where(group: "Item")

    respond_to do |format|
      if @item.update(item_params)
        format.html { redirect_to hscheme_items_url, notice: 'Item was successfully updated.' }
        format.json { render :show, status: :ok, location: @item }
      else
        format.html { render :edit }
        format.json { render json: @item.errors, status: :unprocessable_entity }
      end
    end
  end

  # DELETE /items/1
  # DELETE /items/1.json
  def destroy
    @item.destroy
    respond_to do |format|
      format.html { redirect_to hscheme_items_url, notice: 'Item was successfully destroyed.' }
      format.json { head :no_content }
      # format.js   { render :layout => false }
    end
  end

  def analytics
    type = params[:type]
    date_limit = case type
                 when 'daily'
                  DateTime.current.all_day
                 when 'weekly'
                   DateTime.current.all_week
                 when 'monthly'
                   DateTime.current.all_month
                 when 'yearly'
                   DateTime.current.all_year
                 else
                   DateTime.current.all_day
                 end

    if params[:q].present?
      if params[:q][:created_at_gteq].present?
        params[:q][:created_at_gteq] =
          params[:q][:created_at_gteq].to_date.beginning_of_day
      end
      if params[:q][:created_at_lteq].present?
        params[:q][:created_at_lteq] =
          params[:q][:created_at_lteq].to_date.end_of_day
      end
     
      @q = Item.joins(:item_type).ransack(params[:q])
    else
      @q = Item.joins(:item_type).where(created_at: date_limit).ransack
    end

    @item_type_count = @q.result.group('item_types.title').count
    @the_item_cost = @q.result.group('item_types.title').sum(:cost)
    @the_item_sale = @q.result.group('item_types.title').sum(:sale)
    @single_item_cost = @q.result.group('items.title').sum(:cost)
    @single_item_sale = @q.result.group('items.title').sum(:sale)
    @purchase_type_count = @q.result.group(:purchase_type).count
    @cost_by_date = @q.result.group('date(items.created_at)').sum(:cost)
    @sale_by_date = @q.result.group('date(items.created_at)').sum(:sale)
    @items_by_date = @q.result.group('date(items.created_at)').count
  
    respond_to do |format|
      format.js
    end
  end

  def view_history
    @start_date = Date.today.beginning_of_month
    @end_date =  Date.today.end_of_month
    if params[:q].present?
      @start_date = params[:q][:created_at_gteq] if params[:q][:created_at_gteq].present?
      @end_date = params[:q][:created_at_lteq] if params[:q][:created_at_lteq].present?
      @item_id = params[:q][:item_id_eq] if params[:q][:item_id_eq].present?
      params[:q][:created_at_lteq] = params[:q][:created_at_lteq].to_date.end_of_day if params[:q][:created_at_lteq].present?
    end
    @event = %w[create update destroy]
    @q = PaperTrail::Version.where(item_type:"Item").order('created_at desc').ransack(params[:q])
    @item_logs = @q.result.page(params[:page])
    respond_to do |format|
      format.js
    end
  end
  
  def get_item_data
    item = Item.find_by(id: params[:item_id])
    respond_to do |format|
      format.json { render json: {status: 'success',cost: item.cost,sale: item.sale,stock: item.stock}, status: :ok}
    end
  end

  private
    # Use callbacks to share common setup or constraints between actions.
    def set_item
      @item = Item.find(params[:id])
    end
    def download_orders_csv_file

      headers = ['ID', 'Item type', 'Title', 'Code', 'Cost', 'Sale', 'Minimum', 'Optimal']
  
      rows = @q.result.map do |item|
        id = item.id
        item_type = item.item_type.title
        title = item.title
        code = item.code
        cost = item.cost.to_f.round(2)
        sale = item.sale.to_f.round(2)
        minimum = item.minimum.to_f.round(2)
        optimal = item.optimal
        [id, item_type, title, code, cost, sale, minimum, optimal]
      end
  
      csv_data = CSV.generate(headers: true) do |csv|
        csv << headers
        rows.each { |row| csv << row }
      end
  
      filename = "Items--#{Date.today}.csv"
      send_data csv_data, filename: filename, disposition: :attachment
    end

    # Never trust parameters from the scary internet, only allow the white list through.

    def item_params
      params.require(:item).permit(:item_type_id,:product_group_id,:product_category_id,:product_sub_category_id, :title, :code, :minimum, :optimal, :maximun, :comment, :status, :quantity_type, :weight_type, :stock,:cost,:sale, :measurement_quantity, :purchase_type)
    end

    def total_count_for_index
      @total_cost = @items.sum(:cost)
      @total_sale = @items.sum(:sale)
      @total_optimal = @items.sum(:optimal)
      @total_minimum = @items.sum(:minimum)
      @total_maximum = @items.sum(:maximun)
    end
    def export_file
      export_data('Item')
    end
end
