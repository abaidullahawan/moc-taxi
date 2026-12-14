class ChartOfAccountsController < ApplicationController
  include PdfCsvGeneralMethod
  include ChartOfAccountsHelper

  before_action :check_access
  before_action :set_chart_of_account, only: %i[show edit update destroy get_children]

  # GET /chart_of_accounts or /chart_of_accounts.json
  def index
    @q = ChartOfAccount.where(parent_id: nil).ransack(params[:q])
    @chart_of_accounts = @q.result.page(params[:page])

    @links_count = ChartOfAccountLink.group(:chart_of_account_id).count

    download_coa_pdf_file if params[:pdf].present?
    download_coa_csv_file if params[:csv].present?
  end

  # GET /chart_of_accounts/1 or /chart_of_accounts/1.json
  def show; end

  # GET /chart_of_accounts/new
  def new
    @parent = ChartOfAccount.find(params[:parent_id]) if params[:parent_id].present?
    @chart_of_account = ChartOfAccount.new
  end

  # GET /chart_of_accounts/1/edit
  def edit; end

  # POST /chart_of_accounts or /chart_of_accounts.json
  def create
    @chart_of_account = ChartOfAccount.new(chart_of_account_params)

    respond_to do |format|
      if @chart_of_account.save
        format.html { redirect_to chart_of_accounts_url, notice: 'Chart of account was successfully created.' }
        format.json { render :show, status: :created, location: @chart_of_account }
      else
        format.html { render :new, status: :unprocessable_entity }
        format.json { render json: @chart_of_account.errors, status: :unprocessable_entity }
      end
    end
  end

  # PATCH/PUT /chart_of_accounts/1 or /chart_of_accounts/1.json
  def update
    respond_to do |format|
      if @chart_of_account.update(chart_of_account_params)
        format.html { redirect_to chart_of_accounts_url, notice: 'Chart of account was successfully updated.' }
        format.json { render :show, status: :ok, location: @chart_of_account }
      else
        format.html { render :edit, status: :unprocessable_entity }
        format.json { render json: @chart_of_account.errors, status: :unprocessable_entity }
      end
    end
  end

  # DELETE /chart_of_accounts/1 or /chart_of_accounts/1.json
  def destroy
    @chart_of_account.destroy

    respond_to do |format|
      format.html { redirect_to chart_of_accounts_url, notice: 'Chart of account was successfully destroyed.' }
      format.json { head :no_content }
    end
  end

  def get_children
    @links_count = ChartOfAccountLink.group(:chart_of_account_id).count
    @children = @chart_of_account.children
    @chartables = @chart_of_account.chart_of_account_links
    respond_to do |format|
      format.js
    end
  end

  private

  def set_chart_of_account
    @chart_of_account = ChartOfAccount.find(params[:id])
  end

  def download_coa_pdf_file
    coa = @q.result
    get_data_for_coa_pdf(coa)
    generate_pdf(@hierarchy_data, "Chart-of-Account-#{@hierarchy_data.count}-#{DateTime.now.strftime('%d-%m-%Y-%H-%M')}",
                 'pdf.html', 'A4', false, 'chart_of_accounts/index.pdf.erb')
  end

  def download_coa_csv_file
    coa = ChartOfAccount.all
    header_for_csv = %w[Id Title Parent Code Nature Area Balance]
    data_for_csv = get_data_for_coa_csv(coa)
    generate_csv(data_for_csv, header_for_csv,
                 "Chart-of-Account-Total-#{coa.count}-#{DateTime.now.strftime('%d-%m-%Y-%H-%M')}")
  end

  # Only allow a list of trusted parameters through.
  def chart_of_account_params
    params.require(:chart_of_account).permit(:title, :parent_id, :balance, :status, :code, :nature, :area)
  end
end
