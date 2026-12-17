# frozen_string_literal: true

class V2::Zerobase::MaintenancesController < ApplicationController
  include PdfCsvGeneralMethod
  include V2::Pos::CitiesHelper
  include MaintenancesHelper

  before_action :check_access_allow_missing_module
  before_action :set_per_page_pagination, only: %i[index]
  before_action :set_basic_data
  before_action :load_maintenance_pos_settings
  before_action :refresh_maintenance_columns!
  before_action :load_maintenance_accounts
  before_action :set_model_object, only: %i[show edit update destroy]

  def index
    @q = Maintenance.ransack(params[:q])
    @q.sorts = 'id desc' if @q.result.count.positive? && @q.sorts.empty?

    @model_listing = @q.result(distinct: true).page(params[:page]).per(@custom_pagination)
    @model_listing_total = @q.result(distinct: true).count
    @maintenances = @model_listing

    @reports = Report.where(report_model: @table_name)
    @pdf_templates = PdfTemplate.where(table_name: @table_name)
    @csv_templates = CsvTemplate.where(table_name: @table_name)

    if params[:pdf].present?
      @maintenances = @q.result(distinct: true)
      download_maintenances_pdf_file
      return
    end

    if params[:csv].present?
      @maintenances = @q.result(distinct: true)
      download_maintenances_csv_file
      return
    end
  end

  def show
    @maintenance = @model_object
  end

  def new
    @model_object = Maintenance.new
    @maintenance = @model_object
  end

  def edit
    @maintenance = @model_object
  end

  def create
    @model_object = Maintenance.new(model_object_params)
    @maintenance = @model_object

    if @model_object.save
      redirect_to maintenances_index_path, notice: 'Maintenance was successfully created.'
    else
      render :new, status: :unprocessable_entity
    end
  end

  def update
    @maintenance = @model_object
    if @model_object.update(model_object_params)
      redirect_to maintenances_index_path, notice: 'Maintenance was successfully updated.'
    else
      render :edit, status: :unprocessable_entity
    end
  end

  def destroy
    @model_object.destroy
    respond_to do |format|
      flash.now[:notice] = 'Maintenance was successfully deleted.'
      format.js
      format.html { redirect_to maintenances_index_path, notice: 'Maintenance was successfully deleted.' }
      format.json { head :no_content }
    end
  end

  private

  def set_model_object
    @model_object = Maintenance.find(params[:id])
  end

  def set_basic_data
    @table_name = 'maintenances'
    @object_name = 'maintenance'
    @model_name = 'Maintenance'
  end

  def load_maintenance_pos_settings
    @pos_staff = @pos_setting&.extra_settings&.dig('staff_name') || {}
    @pos_item = @pos_setting&.extra_settings&.dig('item') || {}
    @pos_product = @pos_setting&.extra_settings&.dig('product_change') || {}
  end

  def load_maintenance_accounts
    @accounts = Account.all
  end

  def refresh_maintenance_columns!
    return if maintenance_table_has_payment_columns?

    Maintenance.reset_column_information
    @maintenance_payment_schema_missing = true unless maintenance_table_has_payment_columns?
  end

  def maintenance_table_has_payment_columns?
    cols = Maintenance.connection.schema_cache.columns_hash('maintenances') ||
           Maintenance.connection.columns(:maintenances)
    names = cols.is_a?(Hash) ? cols.keys : cols.map(&:name)
    names.include?('account_id') && names.include?('debit')
  end
  helper_method :maintenance_table_has_payment_columns?

  def model_object_params
    params.require(:maintenance).permit(
      :staff_name, :item, :range, :product_change, :comment, :image,
      :account_id, :debit, :created_at
    )
  end

  def download_maintenances_pdf_file
    sorted_data
    generate_pdf(@sorted_data.as_json, 'Maintenances', 'pdf.html', 'A4', false, 'maintenances/index.pdf.erb')
  end

  def download_maintenances_csv_file
    header_for_csv = %w[Staff_name Item Range Product_change Comment Payment Created_at]
    data_for_csv = get_data_for_maintenance_csv
    generate_csv(data_for_csv, header_for_csv, 'Maintenances')
  end

  def maintenances_index_path
    v2_route("v2_#{@pos_setting_sys_type_downcase}_maintenances_path")
  end
  helper_method :maintenances_index_path
end