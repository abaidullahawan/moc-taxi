class MaintenancesController < ApplicationController
  before_action :redirect_html_to_v2_shell, only: %i[index new show edit]
  before_action :set_maintenance, only: %i[ show edit update destroy ]
  before_action :refresh_maintenance_columns!
  before_action :load_maintenance_accounts, only: %i[index new edit create update]
  include PdfCsvGeneralMethod
  include MaintenancesHelper

  require 'tempfile'
  require 'csv'

  # GET /maintenances or /maintenances.json
  def index

    @pos_staff = @pos_setting&.extra_settings&.dig('staff_name')
    @pos_item = @pos_setting&.extra_settings&.dig('item')
    @pos_product = @pos_setting&.extra_settings&.dig('product_change')

    @q = Maintenance.ransack(params[:q])
    @q.sorts = 'id desc' if @q.result.count > 0 && @q.sorts.empty?
    @custom_pagination = params[:limit].present? ? params[:limit] : 25
    @custom_pagination = @pos_setting.custom_pagination['countries'] if @pos_setting&.custom_pagination.present? && @pos_setting&.custom_pagination['countries'].present?
    @maintenances = @q.result(distinct: true).page(params[:page]).per(@custom_pagination)
    download_maintenances_pdf_file if params[:pdf].present?
    download_maintenances_csv_file if params[:csv].present?
  end

  # GET /maintenances/1 or /maintenances/1.json
  def show
  end

  # GET /maintenances/new
  def new
    @pos_staff = @pos_setting&.extra_settings&.dig('staff_name')
    @pos_item = @pos_setting&.extra_settings&.dig('item')
    @pos_product = @pos_setting&.extra_settings&.dig('product_change')

    @maintenance = Maintenance.new
  end

  # GET /maintenances/1/edit
  def edit
    @pos_staff = @pos_setting&.extra_settings&.dig('staff_name')
    @pos_item = @pos_setting&.extra_settings&.dig('item')
    @pos_product = @pos_setting&.extra_settings&.dig('product_change')

  end

  # POST /maintenances or /maintenances.json
  def create
    @pos_staff = @pos_setting&.extra_settings&.dig('staff_name')
    @pos_item = @pos_setting&.extra_settings&.dig('item')
    @pos_product = @pos_setting&.extra_settings&.dig('product_change')

    @maintenance = Maintenance.new(maintenance_params)

    respond_to do |format|
      if @maintenance.save
        format.html { redirect_to maintenances_path, notice: "Maintenance was successfully created." }
        format.json { render :show, status: :created, location: @maintenance }
      else
        format.html { render :new, status: :unprocessable_entity }
        format.json { render json: @maintenance.errors, status: :unprocessable_entity }
      end
    end
  end

  # PATCH/PUT /maintenances/1 or /maintenances/1.json
  def update
    @pos_staff = @pos_setting&.extra_settings&.dig('staff_name')
    @pos_item = @pos_setting&.extra_settings&.dig('item')
    @pos_product = @pos_setting&.extra_settings&.dig('product_change')

    respond_to do |format|
      if @maintenance.update(maintenance_params)
        format.html { redirect_to maintenances_path, notice: "Maintenance was successfully updated." }
        format.json { render :show, status: :ok, location: @maintenance }
      else
        format.html { render :edit, status: :unprocessable_entity }
        format.json { render json: @maintenance.errors, status: :unprocessable_entity }
      end
    end
  end

  # DELETE /maintenances/1 or /maintenances/1.json
  def destroy
    @maintenance.destroy

    respond_to do |format|
      format.html { redirect_to maintenances_path, notice: "Maintenance was successfully destroyed." }
      format.json { head :no_content }
    end
  end

  private

    def redirect_html_to_v2_shell
      return unless request.format.html?

      sys = @pos_setting_sys_type_downcase
      target = case action_name
               when 'index' then v2_route("v2_#{sys}_maintenances_path")
               when 'new' then v2_route("new_v2_#{sys}_maintenance_path")
               when 'show' then v2_route("v2_#{sys}_maintenance_path", params[:id])
               when 'edit' then v2_route("edit_v2_#{sys}_maintenance_path", params[:id])
               end
      redirect_to target if target.present? && target != '#'
    end

    # Use callbacks to share common setup or constraints between actions.
    def set_maintenance
      @maintenance = Maintenance.find(params[:id])
    end

    # Only allow a list of trusted parameters through.
    def maintenance_params
      params.require(:maintenance).permit(
        :staff_name, :item, :range, :product_change, :comment, :image,
        :account_id, :debit, :created_at
      )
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

    def download_maintenances_pdf_file
      sorted_data
      generate_pdf(@sorted_data.as_json, 'Maintenances', 'pdf.html', 'A4', false, 'maintenances/index.pdf.erb')
    end
  
    def download_maintenances_csv_file
      header_for_csv = %w[Staff_name Item Range Product_change Comment Created_at]
      data_for_csv = get_data_for_maintenance_csv
      generate_csv(data_for_csv, header_for_csv, 'Maintenances')
    end
end
