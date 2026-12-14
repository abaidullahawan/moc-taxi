# frozen_string_literal: true

class V2::Zerobase::AnalyticsController < ApplicationController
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
	include V2::Concerns::PdfTemplateElements
	include V2::Concerns::Users
  include V2::Concerns::AccountTypes
  include V2::Concerns::ItemTypes
  include V2::Concerns::ProductCategories
  include V2::Concerns::ProductSubCategories
  include V2::Concerns::SysUsers
  include V2::Concerns::UserTypes
  include V2::Concerns::UserGroups
  include V2::Concerns::Products
  include V2::Concerns::Items
  include V2::Concerns::Staffs
  include V2::Concerns::Payments
  include V2::Concerns::ProductStocks
  include V2::Concerns::ExpenseTypes
  include V2::Concerns::ExpenseVouchers
  include V2::Concerns::Expenses
  include V2::Concerns::LedgerBooks
  include V2::Concerns::StaffLedgerBooks
  include V2::Concerns::DealTypes
  include V2::Concerns::TaskTypes
  include V2::Concerns::FollowUps
  include V2::Concerns::LeadProjects
  include V2::Concerns::LeadStatuses
  include V2::Concerns::LeadSources
  include V2::Concerns::ClientStatuses
  include V2::Concerns::Leads
  include V2::Concerns::ContractTypes
  include V2::Concerns::Contracts
  include V2::Concerns::CallLogs
  include V2::Concerns::Pools
  include V2::Concerns::StockTransfers
  include V2::Concerns::Sales
  include V2::Concerns::Purchases

	before_action :check_access
  before_action :set_table_name
  before_action :set_model

  def index
    @reports = Report.where(report_model: @table_name)
    @tab = params[:title].present?

    if calendar_only_contract_request?
      payload = V2::Analytics::ContractCalendarPayload.call(
        relation: Contract.all,
        request_params: params
      )
      respond_to do |format|
        format.json { render json: payload }
      end
      return
    end

    # The report cards link with ?title=, not ?report_type=, so every card used to
    # fall through to `@reports.first` and draw the same report. Accept either,
    # and resolve it against the persisted reports rather than sending an
    # arbitrary param straight to `send`.
    requested   = params[:report_type].presence || params[:title].presence
    report      = @reports.detect { |r| normalize_title(r.title) == normalize_title(requested) }
    report    ||= @reports.first
    report_type = report&.title
    method_name = normalize_title(report_type).presence
    method_name = nil unless method_name && respond_to?(method_name, true)
    @report_title = report_type

    @type = params[:type] || "monthly"

    date_limit =
      case @type
      when "weekly"  then Date.current.all_week
      when "monthly" then Date.current.all_month
      when "yearly"  then Date.current.all_year
      when "all_time" then 100.years.ago.beginning_of_year..Date.current.end_of_year
      else Date.current.all_day
      end

    # 🧠 Default filter (if no user filters applied)
    if params[:q].present?
      params[:q][:created_at_gteq] = params[:q][:created_at_gteq].to_date.beginning_of_day if params[:q][:created_at_gteq].present?
      params[:q][:created_at_lteq] = params[:q][:created_at_lteq].to_date.end_of_day if params[:q][:created_at_lteq].present?
      @q = @model.ransack(params[:q])
    else
      # Default filter to current month
      @q = @model.ransack(created_at_gteq: date_limit.first, created_at_lteq: date_limit.last)
    end

    if method_name.present?
      @model_details = send(method_name, @model_name, @q)
    else
      @model_details = { error: report_type.present? ?
                                   "No analytics are implemented for the report \"#{report_type}\" yet." :
                                   "No reports are defined for #{@table_name.humanize.downcase}." }
    end

    respond_to do |format|
      format.js   { render locals: { data: @model_details } }
      format.html { render locals: { data: @model_details } }
      format.json { render json: { model: @table_name, type: @type, report_type: report_type, data: @model_details } }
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

  # Convert a report title into a method-friendly name
  def normalize_title(title)
    title.to_s.strip.downcase.gsub(/\s+/, "_")
  end

  def calendar_only_contract_request?
    return false unless @model_name == 'Contract'

    v = params[:calendar_only]
    return true if v == true || v == 1

    %w[1 true t yes on].include?(v.to_s.downcase)
  end
end
