# frozen_string_literal: true

# Kashaff / transfer remarks (taxi) on the v2 Tailwind CRM shell.
class V2::Zerobase::RemarksController < ApplicationController
  include PdfCsvGeneralMethod
  include V2::Pos::CitiesHelper

  before_action :check_access_allow_missing_module
  before_action :set_per_page_pagination, only: %i[index]
  before_action :set_basic_data
  before_action :set_model_object, only: %i[show edit update destroy]

  # GET /remarks
  def index
    @q = Remark.ransack(params[:q])
    @q.sorts = 'id desc' if @q.result.count.positive? && @q.sorts.empty?

    @model_listing = @q.result.page(params[:page]).per(@custom_pagination)
    @model_listing_total = @q.result.count

    @reports = Report.where(report_model: @table_name)
    @pdf_templates = PdfTemplate.where(table_name: @table_name)
    @csv_templates = CsvTemplate.where(table_name: @table_name)

    if params[:submit_pdf_staff_with].present?
      @remarks = @q.result
      print_pdf('transfer list', 'pdf.html', 'A4')
      return
    end

    download_pdf_file(table_name: @table_name, method_name: 'index', controller_name: "#{@table_name}_controller") if params[:pdf].present?
    download_csv_file(table_name: @table_name, method_name: 'index', controller_name: "#{@table_name}_controller") if request[:csv].present?
  end

  def show
    if params[:pdf].present?
      @remark = @model_object
      print_pdf('total_expense', 'pdf_plan.html', 'A4')
      return
    end

    @remark = @model_object
  end

  def new
    @model_object = Remark.new
  end

  def edit; end

  def create
    @model_object = Remark.new(model_object_params)
    assign_kashaff_parent!(@model_object)
    @model_object.extra_data = params[:remark]
    @model_object.message = params[:remarks]

    if @model_object.save
      redirect_to remarks_index_path, notice: 'Remark was successfully created.'
    else
      render :new, status: :unprocessable_entity
    end
  end

  def update
    if @model_object.update(model_object_params)
      @model_object.extra_data = params[:remark]
      @model_object.message = params[:remarks]
      @model_object.save!
      redirect_to remarks_index_path, notice: 'Remark was successfully updated.'
    else
      render :edit, status: :unprocessable_entity
    end
  end

  def destroy
    @model_object.destroy
    respond_to do |format|
      flash.now[:notice] = 'Remark was successfully deleted.'
      format.js
      format.html { redirect_to remarks_index_path, notice: 'Remark was successfully deleted.' }
      format.json { head :no_content }
    end
  end

  private

  def set_model_object
    @model_object = Remark.find(params[:id])
  end

  def set_basic_data
    @table_name = 'remarks'
    @object_name = 'remark'
    @model_name = 'Remark'
  end

  def model_object_params
    params.require(:remark).permit(
      :user, :from_phone, :from_cnic, :body, :message, :comment,
      :remark_type, :remarkable_id, :remarkable_type, :created_at
    )
  end

  def assign_kashaff_parent!(remark)
    remark.remarkable_type = 'PosSetting'
    remark.remarkable_id = PosSetting.last.id
  end

  def remarks_index_path
    v2_route("v2_#{@pos_setting_sys_type_downcase}_remarks_path")
  end
  helper_method :remarks_index_path

  def kashaff_page_title
    @pos_setting_sys_type == 'Taxi' ? 'Kashaff' : 'Remarks'
  end
  helper_method :kashaff_page_title
end