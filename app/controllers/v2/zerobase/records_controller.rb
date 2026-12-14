# frozen_string_literal: true

class V2::Zerobase::RecordsController < ApplicationController
  # Charts and record lists of sales / purchases read only the user's
  # history (HistoryAccess).
  reads_within_history
	include V2::Concerns::Cities
	include V2::Concerns::Countries
	include V2::Concerns::Departments
	include V2::Concerns::Accounts
	include V2::Concerns::CsvTemplates
	include V2::Concerns::PdfTemplates
	include V2::Concerns::Reports

	before_action :check_access
  before_action :set_table_name
  before_action :set_model

  def index
    builder = ChartBuilder.new(@model_name, @pos_setting_sys_type_downcase, @table_name, params)
    result = builder.build

    @charts = result[:charts]
    @charts_data = result[:charts_data]


    respond_to do |format|
      format.js
    end
  end

  private

	def set_table_name
		@table_name = params[:model].underscore.pluralize
		@object_name = params[:model].downcase
		@model_name = params[:model].classify
	end


  def set_model
    @model = @model_name.constantize
  rescue NameError
    render json: { error: "Invalid model" }, status: :unprocessable_entity
  end
end
