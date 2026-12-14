class DailySalesController < ApplicationController
	before_action :check_access
  before_action :set_daily_sale, only: [:show, :edit, :update, :destroy]
  include PdfCsvGeneralMethod


  # GET /daily_sales
  # GET /daily_sales.json
  def index
      @q = DailySale.ransack(params[:q])

    if @q.result.count > 0
      @q.sorts = 'id desc' if @q.sorts.empty?
    end
    @options_for_select = DailySale.all
    @custom_pagination = params[:limit].present? ? params[:limit] : 25
    @custom_pagination = @pos_setting.custom_pagination['daily_sales'] if @pos_setting&.custom_pagination.present? && @pos_setting&.custom_pagination['daily_sales'].present?
    @daily_sales = @q.result(distinct: true).page(params[:page]).per(@custom_pagination)
    if params[:submit_pdf_staff_with].present?
      if @q.result.count > 0
        @q.sorts = 'created_at desc' if @q.sorts.empty?
      end
      @daily_sales=@q.result(distinct: true)
      request.format = 'pdf'
      respond_to do |format|
        format.html
        format.pdf do
          render pdf: 'index_staff_wise',
          layout: 'pdf.html',
          page_size: 'A4',
          margin_top: '0',
          margin_right: '0',
          margin_bottom: '0',
          margin_left: '0',
          encoding: "UTF-8",
          footer:  {             # optional, use 'pdf_plain' for a pdf_plain.html.pdf.erb file, defaults to main layout
            right: '[page] of [topage]'},
          # Was hard-coded `true` — a leftover debug flag, so this "Sale/Cash PDF
          # A4" button only ever showed HTML. ?debug=1 still gives the HTML view.
          show_as_html: params[:debug].present?
        end
      end
    end
    if params[:export_data].present?
      request.format = 'csv'
      export_file
    end
  end

  # GET /daily_sales/1
  # GET /daily_sales/1.json
  def show
  end

  # GET /daily_sales/new
  def new
    @daily_sale = DailySale.new
  end

  # GET /daily_sales/1/edit
  def edit
  end

  # POST /daily_sales
  # POST /daily_sales.json
  def create
    @daily_sale = DailySale.new(daily_sale_params)

    respond_to do |format|
      if @daily_sale.save
        format.html { redirect_to daily_sales_url, notice: 'Daily sale was successfully created.' }
        format.json { render :show, status: :created, location: @daily_sale }
      else
        format.html { render :new }
        format.json { export_filerender json: @daily_sale.errors, status: :unprocessable_entity }
      end
    end
  end

  # PATCH/PUT /daily_sales/1
  # PATCH/PUT /daily_sales/1.json
  def update
    respond_to do |format|
      if @daily_sale.update(daily_sale_params)
        format.html { redirect_to daily_sales_url, notice: 'Daily sale was successfully updated.' }
        format.json { render :show, status: :ok, location: @daily_sale }
      else
        format.html { export_filerender :edit }
        format.json { render json: @daily_sale.errors, status: :unprocessable_entity }
      end
    end
  end

  # DELETE /daily_sales/1
  # DELETE /daily_sales/1.json
  def destroy
    @daily_sale.destroy
    respond_to do |format|
      format.html { redirect_to daily_sales_url, notice: 'Daily sale was successfully destroyed.' }
      format.json { render :show, status: :ok, location: @daily_sale }
      # format.js   { render :layout => false }
    end
  end

  def view_history
    @start_date = Date.today.beginning_of_month
    @end_date = Date.today.end_of_month
    if params[:q].present?
      @start_date = params[:q][:created_at_gteq] if params[:q][:created_at_gteq].present?
      @end_date = params[:q][:created_at_lteq] if params[:q][:created_at_lteq].present?
      @item_id = params[:q][:item_id_eq] if params[:q][:item_id_eq].present?
      if params[:q][:created_at_lteq].present?
        params[:q][:created_at_lteq] =
          params[:q][:created_at_lteq].to_date.end_of_day
      end
    end
    @event = %w[create update destroy]
    @q = PaperTrail::Version.where(item_type: 'DailySale').order('created_at desc').ransack(params[:q])
    @daily_sale_logs = @q.result.page(params[:page])
    respond_to do |format|
      format.js
    end
  end

  def analytics
    type = params[:type]
    case type
    when 'weekly'
      date_limit = DateTime.current.all_week
    when 'monthly'
      date_limit = DateTime.current.all_month
    when 'yearly'
      date_limit = DateTime.current.all_year
    else
      date_limit = DateTime.current.all_day
    end

    if params[:q].present?
      
      params[:q][:created_at_gteq] = params[:q][:created_at_gteq].to_date.beginning_of_day if params[:q][:created_at_gteq].present?
      params[:q][:created_at_lteq] = params[:q][:created_at_lteq].to_date.end_of_day if params[:q][:created_at_lteq].present?
      @q = DailySale.ransack(params[:q])
    else
      
      @q = DailySale.where(created_at: date_limit).ransack(params[:q])
    end
    @daily_sale_morning = @q.result.group('date(created_at)').where(shift: "Morning").sum(:sale)
    @daily_sale_evening = @q.result.group('date(created_at)').where(shift: "Evening").sum(:sale)
    @daily_cash_morning = @q.result.group('date(created_at)').where(shift: "Morning").sum(:cash_out)
    @daily_cash_evening = @q.result.group('date(created_at)').where(shift: "Evening").sum(:cash_out)

    respond_to do |format|
      format.js
    end
  end

  private
    # Use callbacks to share common setup or constraints between actions.
    def set_daily_sale
      @daily_sale = DailySale.find(params[:id])
    end

    # Never trust parameters from the scary internet, only allow the white list through.
    def daily_sale_params
      params.require(:daily_sale).permit(:sale, :cash_out, :shift, :comment, :created_at, :updated_at)
    end
    def export_file
      export_data('DailySale')
    end
end
