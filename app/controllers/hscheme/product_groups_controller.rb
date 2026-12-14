class Hscheme::ProductGroupsController < ApplicationController
  before_action :set_product_group, only: %i[ show edit update destroy ]
  before_action :check_access
  include PdfCsvGeneralMethod
  include ProductCategoriesHelper

  require 'tempfile'
  require 'csv'

  # GET /product_groups or /product_groups.json
  def index
    @product_groups = ProductGroup.all
    @q = ProductGroup.ransack(params[:q])
    @q.sorts = 'id asc' if @q.sorts.empty? && @q.result.count.positive?
    @options_for_select = ProductGroup.all
    @custom_pagination = params[:limit].present? ? params[:limit] : 25
    @custom_pagination = @pos_setting.custom_pagination['product_groups'] if @pos_setting&.custom_pagination.present? && @pos_setting&.custom_pagination['product_groups'].present?
    @product_groups = @q.result.page(params[:page]).per(@custom_pagination)

    if params[:csv].present?
      request.format = 'csv'
      download_product_groups_csv_file
    end
    download_product_groups_pdf_file if params[:pdf].present?
    send_email_file if params[:email].present?
    if params[:export_data].present?
      request.format = 'csv'
      export_file
    end

    @total_groups_count = Product.joins(:product_group).group("product_groups.title").count

    @groups_title = @total_groups_count.keys.map { |a| a.gsub(' ', '-') }
    @groups_unit = @total_groups_count.values

    respond_to do |format|
      format.pdf
      format.csv
      format.js
      format.html
    end
  end

  # GET /product_groups/1 or /product_groups/1.json
  def show
    respond_to do |format|
      format.js
      format.html
    end
  end

  # GET /product_groups/new
  def new
    @product_group = ProductGroup.new
  end

  # GET /product_groups/1/edit
  def edit
    respond_to do |format|
      format.js
    end
  end

  # POST /product_groups or /product_groups.json
  def create
    @product_group = ProductGroup.new(product_group_params)

    respond_to do |format|
      if @product_group.save
        format.html { redirect_to hscheme_product_groups_path, notice: "Unit category was successfully created." }
        format.json { render :show, status: :created, location: @product_group }
      else
        format.html { render :new, status: :unprocessable_entity }
        format.json { render json: @product_group.errors, status: :unprocessable_entity }
      end
    end    
  end

  # PATCH/PUT /product_groups/1 or /product_groups/1.json
  def update
    respond_to do |format|
      if @product_group.update(product_group_params)
        format.html { redirect_to hscheme_product_groups_path, notice: "Unit category was successfully updated." }
        format.json { render :show, status: :ok, location: @product_group }
      else
        format.html { render :edit, status: :unprocessable_entity }
        format.json { render json: @product_group.errors, status: :unprocessable_entity }
      end
    end
  end

  # DELETE /product_groups/1 or /product_groups/1.json
  def destroy
    @product_group.destroy

    respond_to do |format|
      format.html { redirect_to hscheme_product_groups_path, notice: "Product group was successfully destroyed." }
      format.json { head :no_content }
    end
  end

  private
    # Use callbacks to share common setup or constraints between actions.
    def set_product_group
      @product_group = ProductGroup.find(params[:id])
    end

    # Only allow a list of trusted parameters through.
    def product_group_params
      params.require(:product_group).permit(:code, :title, :comment, :group)
    end
end
