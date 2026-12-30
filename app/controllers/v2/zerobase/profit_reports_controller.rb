# frozen_string_literal: true

# Profit Reports controller (v2).
# The user picks a date range per data source (sale, purchase, expense,
# salary); on create the totals for those ranges are fetched and snapshotted
# on the report, and the net profit is computed from them.
class V2::Zerobase::ProfitReportsController < ApplicationController
  include PdfCsvGeneralMethod

  before_action :check_access
  before_action :set_per_page_pagination, only: %i[index]
  before_action :set_basic_data
  before_action :set_model_object, only: %i[show edit update destroy recalculate]

  require 'tempfile'
  require 'csv'

  # GET /v2/:ns/profit_reports
  def index
    @options_for_select = @model_name.constantize.all
    @options_for_archive_select = @model_name.constantize.only_deleted

    @q = @model_name.constantize.ransack(params[:q])
    @deleted = @model_name.constantize.only_deleted.ransack(params[:d], search_key: :d)
    @q.sorts = 'id desc' if @q.sorts.empty?
    @deleted.sorts = 'id desc' if @deleted.sorts.empty?

    @model_listing = @q.result.page(params[:page]).per(@custom_pagination)
    @deleted_data = @deleted.result.page(params[:page]).per(@custom_pagination)

    @csv_templates = CsvTemplate.where(table_name: @table_name)
    @pdf_templates = PdfTemplate.where(table_name: @table_name)
    @reports = Report.where(report_model: @table_name)

    @deleted_total = @deleted.result.count
    @model_listing_total = @q.result.count

    download_csv_file(table_name: @table_name, method_name: 'index', controller_name: "#{@table_name}_controller") if request[:csv].present?
    download_pdf_file(table_name: @table_name, method_name: 'index', controller_name: "#{@table_name}_controller") if params[:pdf].present?
    send_email_file if params[:email].present?
    export_file if params[:export_data].present?

    @company_type = super_admin_company_name
    pdf_paths = export_file_paths(:pdf, "#{@table_name}_controller")
    csv_paths = export_file_paths(:csv, "#{@table_name}_controller")
    @all_files = (pdf_paths + csv_paths).sort_by { |path| File.mtime(path) }.reverse.map { |path| File.basename(path) }
  end



  # GET /v2/:ns/profit_reports/1
  def show
    @versions = PaperTrail::Version
                .where(item_type: @model_name, item_id: @model_object.id)
                .order(created_at: :desc)
                .limit(20)

    user_ids = @versions.pluck(:whodunnit).uniq.compact
    @user_list = User.where(id: user_ids).pluck(:id, :name).to_h

    # Per-product rows feed the Previous/Closing Stock card totals (the
    # product-wise valuation still happens; only totals are displayed).
    @stock_breakdown = @model_object.stock_breakdown
  end

  # GET /v2/:ns/profit_reports/new
  def new
    @model_object = @model_name.constantize.new(default_ranges)
    @model_object.code = next_report_code
  end

  # GET /v2/:ns/profit_reports/1/edit
  def edit
  end

  # POST /v2/:ns/profit_reports
  def create
    @model_object = @model_name.constantize.new(model_object_params)
    @model_object.code = next_report_code if @model_object.code.blank?
    begin
      @model_object.save!
      @model_object.calculate_totals!
      respond_to do |format|
        format.html { redirect_to model_object_show_url, notice: "#{@model_name.underscore.humanize} was successfully created." }
        format.json { render :show, status: :created, location: @model_object }
      end
    rescue ActiveRecord::RecordInvalid
      respond_to do |format|
        format.html { redirect_to v2_route("new_v2_#{@pos_setting_sys_type_downcase}_#{@object_name}_path"), alert: @model_object.errors.full_messages.join(", ") }
        format.json { render json: @model_object.errors, status: :unprocessable_entity }
      end
    end
  end

  # PATCH/PUT /v2/:ns/profit_reports/1
  def update
    begin
      @model_object.update!(model_object_params)
      @model_object.calculate_totals!
      respond_to do |format|
        format.html { redirect_to model_object_show_url, notice: "#{@model_name.underscore.humanize} was successfully updated." }
        format.json { render :show, status: :ok, location: @model_object }
      end
    rescue ActiveRecord::RecordInvalid
      respond_to do |format|
        format.html { redirect_to v2_route("edit_v2_#{@pos_setting_sys_type_downcase}_#{@object_name}_path", @model_object), alert: @model_object.errors.full_messages.join(", ") }
        format.json { render json: @model_object.errors, status: :unprocessable_entity }
      end
    end
  end

  # PATCH /v2/:ns/profit_reports/1/recalculate
  # Re-fetches the totals for the stored ranges (data may have changed since
  # the report was created).
  def recalculate
    @model_object.calculate_totals!
    redirect_back fallback_location: model_object_show_url,
                  notice: 'Profit report totals were recalculated.'
  end

  # DELETE /v2/:ns/profit_reports/1
  def destroy
    @model_object.destroy! unless @model_object.deleted?
    respond_to do |format|
      flash.now[:notice] = "#{@model_name.underscore.humanize} was successfully Deleted."
      format.js
      format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.underscore.humanize} was successfully Deleted." }
      format.json { render :show, status: :ok, location: @model_object }
    end
  end

  def restore
    @model_object = @model_name.constantize.only_deleted.find(params[:id])
    @model_object.restore!
    respond_to do |format|
      flash.now[:notice] = "#{@model_name.underscore.humanize} was successfully Restored."
      format.js
      format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.underscore.humanize} was successfully Restored." }
    end
  end

  def really_destroy
    @model_object = @model_name.constantize.only_deleted.find(params[:id])
    @model_object.really_destroy!
    respond_to do |format|
      flash.now[:notice] = "#{@model_name.underscore.humanize} was deleted permanently."
      format.js
      format.html { redirect_to v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.underscore.humanize} was deleted permanently." }
    end
  end

  private

  def set_model_object
    # with_deleted: a repeated DELETE for a row already gone must not 404, or
        # crm_scaffold.js falls back to a real POST and flashes on the next page.
        @model_object = @model_name.constantize.with_deleted.find(params[:id])
  end

  def set_basic_data
    @table_name  = 'profit_reports'
    @object_name = 'profit_report'
    @model_name  = 'ProfitReport'
  end

  # Suggested code for a new report (e.g. PFT-0001), based on the next id.
  # Uses with_deleted so archived reports don't cause a duplicate code.
  def next_report_code
    "PFT-%04d" % ((ProfitReport.with_deleted.maximum(:id) || 0) + 1)
  end

  # New reports default every range to the current month.
  def default_ranges
    from = Date.current.beginning_of_month
    to   = Date.current
    { sale_from: from, sale_to: to, purchase_from: from, purchase_to: to,
      expense_from: from, expense_to: to, salary_from: from, salary_to: to }
  end

  def model_object_params
    permitted = params.require(@object_name).permit(:code, :comment, :miscellaneous_amount, :materials_consumed,
                                                    :sale_from, :sale_to, :purchase_from, :purchase_to,
                                                    :expense_from, :expense_to, :salary_from, :salary_to)
    # Drop materials_consumed on company databases that have not run the
    # migration adding the column, so assignment does not raise UnknownAttribute.
    permitted.delete(:materials_consumed) unless ProfitReport.column_names.include?('materials_consumed')
    permitted
  end

  def export_file
    export_data(@model_name.to_s)
  end

  def model_object_show_url
    v2_route("v2_#{@pos_setting_sys_type_downcase}_#{@object_name}_url", @model_object)
  end
end
