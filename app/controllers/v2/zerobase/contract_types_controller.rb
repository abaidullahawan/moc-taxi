# frozen_string_literal: true
class V2::Zerobase::ContractTypesController < ApplicationController
  include PdfCsvGeneralMethod
  include V2::Pos::CitiesHelper

  before_action :check_access
  before_action :set_per_page_pagination, only: %i[index]
  before_action :set_basic_data
  before_action :set_model_object, only: %i[show edit update destroy]

  require 'tempfile'
  require 'csv'

  def index
    base = @model_name.constantize.order(position: :asc, name: :asc)
    @options_for_select = base
    @options_for_archive_select = @model_name.constantize.only_deleted.order(position: :asc, name: :asc)

    @q = base.ransack(params[:q])
    @deleted = @model_name.constantize.only_deleted.ransack(params[:d], search_key: :d)

    @q.sorts = 'id asc' if @q.sorts.empty? && @q.result.any?
    @deleted.sorts = 'id asc' if @deleted.sorts.empty? && @deleted.result.any?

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

    @all_files = (pdf_paths + csv_paths)
                  .sort_by { |path| File.mtime(path) }
                  .reverse
                  .map { |path| File.basename(path) }
  end



  def show
    @versions = PaperTrail::Version
                .where(item_id: @model_object.id, item_type: [@model_name, 'ContractType'])
                .order(created_at: :desc)
                .limit(20)

    user_ids = @versions.pluck(:whodunnit).uniq.compact
    users = User.where(id: user_ids).pluck(:id, :name)
    @user_list = users.to_h
  end

  def new
    @model_object = @model_name.constantize.new
  end

  def edit; end

  def create
    @model_object = @model_name.constantize.new(model_object_params)
    begin
      @model_object.save!
      respond_to do |format|
        format.html { redirect_to send("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.constantize.model_name.human} was successfully created." }
        format.json { render :show, status: :created, location: @model_object }
      end
    rescue ActiveRecord::RecordInvalid
      respond_to do |format|
        format.js { render :create_error }
        format.html { redirect_to send("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_path"), alert: @model_object.errors.full_messages.join(', ') }
      end
    end
  end

  def update
    begin
      @model_object.update!(model_object_params)
      respond_to do |format|
        format.html { redirect_to send("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.constantize.model_name.human} was successfully updated." }
        format.json { render :show, status: :ok, location: @model_object }
      end
    rescue ActiveRecord::RecordInvalid
      respond_to do |format|
        format.js { render :update_error }
        format.html { redirect_to send("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_path"), alert: @model_object.errors.full_messages.join(', ') }
      end
    end
  end

  def destroy
    begin
      @model_object.destroy! unless @model_object.deleted?
      respond_to do |format|
        flash.now[:notice] = "#{@model_name.constantize.model_name.human} was successfully Deleted."
        format.js
        format.html { redirect_to send("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.constantize.model_name.human} was successfully Deleted." }
        format.json { render :show, status: :ok, location: @model_object }
      end
    rescue ActiveRecord::RecordInvalid
      respond_to do |format|
        flash.now[:alert] = @model_object.errors.full_messages.join(', ')
        format.js { render :update_error }
        format.html { redirect_to send("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_path"), alert: @model_object.errors.full_messages.join(', ') }
      end
    end
  end

  def restore
    @model_object = @model_name.constantize.only_deleted.find(params[:id])
    @model_object.restore!

    respond_to do |format|
      flash.now[:notice] = "#{@model_name.constantize.model_name.human} was successfully Restored."
      format.js
      format.html { redirect_to send("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.constantize.model_name.human} was successfully Restored." }
      format.json { render :show, status: :ok, location: @model_object }
    end
  end

  def really_destroy
    @model_object = @model_name.constantize.only_deleted.find(params[:id])
    @model_object.really_destroy!

    respond_to do |format|
      flash.now[:notice] = "#{@model_name.constantize.model_name.human} was deleted permanently."
      format.js
      format.html { redirect_to send("v2_#{@pos_setting_sys_type_downcase}_#{@table_name}_url"), notice: "#{@model_name.constantize.model_name.human} was deleted permanently." }
      format.json { render :show, status: :ok, location: @model_object }
    end
  end

  private

  def set_model_object
    # with_deleted: a repeated DELETE for a row already gone must not 404, or
        # crm_scaffold.js falls back to a real POST and flashes on the next page.
        @model_object = @model_name.constantize.with_deleted.find(params[:id])
  end

  def set_basic_data
    @table_name = 'contract_types'
    @object_name = 'contract_type'
    @model_name = 'ContractType'
    @i18n_model_segment = 'contracttype'
  end

  def model_object_params
    params.require(:contract_type).permit(:code, :name, :description, :position)
  end

  def export_file
    export_data(@model_name.to_s)
  end
end