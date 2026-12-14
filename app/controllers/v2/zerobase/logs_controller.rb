class V2::Zerobase::LogsController < ApplicationController
  include PdfCsvGeneralMethod
  before_action :check_access
  before_action :set_per_page_pagination, only: %i[index]
  before_action :set_log, only: %i[show]
  before_action :set_basic_data

  # GET /item_types
  # GET /item_types.json
  def index   
    @item_types = PaperTrail::Version.distinct.pluck(:item_type).compact.sort
    @start_date = Date.today.beginning_of_month
    @end_date   = Date.today.end_of_month

    if params[:q].present?
      query = params[:q]

      @start_date = query[:created_at_gteq] if query[:created_at_gteq].present?
      @end_date   = query[:created_at_lteq].present? ? query[:created_at_lteq].to_date.end_of_day : @end_date
      @item_id    = query[:item_id_eq] if query[:item_id_eq].present?

      # Ensure params are updated with normalized end date
      query[:created_at_lteq] = @end_date if query[:created_at_lteq].present?
    end

    @event = %w[create update destroy]

    # A limited user's log starts at their history limit (HistoryAccess).
    @q = within_history_logs(PaperTrail::Version.all)
          .order(created_at: :desc)
          .ransack(params[:q])

    @logs = @q.result.page(params[:page]).per(@custom_pagination)

    user_ids = @logs.pluck(:whodunnit).uniq.compact
    users = User.where(id: user_ids).pluck(:id, :name)
    @user_list = users.to_h

    # The page's "Logs PDF A4" button posts submit_pdf. v1 LogsController
    # handled it; this v2 port never did, so the button reloaded the list.
    # Same behaviour as v1: every matching version, not just this page.
    if params[:submit_pdf].present?
      @logs  = @q.result
      @users = User.pluck(:id, :user_name).to_h
      return print_pdf("Activity Log From -#{@start_date} to #{@end_date}", 'pdf.html', 'A4')
    end

    respond_to do |format|
      format.js
      format.html
    end  

  end
  

  # GET /item_types/1
  def show    
  end

  
  private

  # Use callbacks to share common setup or constraints between actions.
  def set_log
    @log = within_history_logs(PaperTrail::Version.all).find_by(id: params[:id])
    refuse_history_access if @log.nil? && PaperTrail::Version.exists?(params[:id])
    raise ActiveRecord::RecordNotFound if @log.nil? && !performed?
  end


  def set_basic_data
    @table_name = 'logs'
    @model_name = 'Log'
  end

end
