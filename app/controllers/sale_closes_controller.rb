# frozen_string_literal: true

# Loans Controller
class SaleClosesController < ApplicationController
  include PdfCsvGeneralMethod
  include SaleClosesHelper
  before_action :check_access
  before_action :set_loan, only: %i[show edit update destroy]
  before_action :set_account, only: %i[new edit update index]

  require 'tempfile'
  require 'csv'

  # GET /sale_closes
  # GET /sale_closes.json
  def index
    @q = SaleClose.ransack(params[:q])
    @sale_closes = @q.result.page(params[:page])
    @total_credit = @sale_closes.sum(:credit)
    @total_debit = @sale_closes.sum(:debit)
    @total_balance = @sale_closes.sum(:balance)

    download_sale_close_pdf_file if params[:pdf].present?
    download_sale_close_csv_file if params[:csv].present?
  end

  # GET /sale_closes/1
  # GET /sale_closes/1.json
  def show; end

  # GET /sale_closes/new
  def new
    @sale_close = SaleClose.new
  end

  # GET /sale_closes/1/edit
  def edit; end

  # POST /sale_closes
  # POST /sale_closes.json
  def create
    @accounts = Account.all

    @sale_close = SaleClose.new(sale_close_params)
    respond_to do |format|
      if @sale_close.save
        PaymentBalanceJob.set(wait: 1.minutes).perform_later(current_user.superAdmin.company_type)
        format.html { redirect_to sale_closes_path, notice: 'Sale Close was successfully created.' }
        format.json { render :show, status: :created, location: @sale_close }
      else
        format.html { render :new }
        format.json { render json: @sale_close.errors, status: :unprocessable_entity }
      end
    end
  end

  # PATCH/PUT /sale_closes/1
  # PATCH/PUT /sale_closes/1.json
  def update
    respond_to do |format|
      if @sale_close.update(sale_close_params)
        account = @sale_close.account
        AccountPaymentJob.perform_later(current_user.superAdmin.company_type, account.id)
        format.html { redirect_to sale_closes_path, notice: 'Sale Close was successfully updated.' }
        format.json { render :show, status: :ok, location: @sale_close }
      else
        format.html { render :edit }
        format.json { render json: @sale_close.errors, status: :unprocessable_entity }
      end
    end
  end

  # DELETE /sale_closes/1
  # DELETE /sale_closes/1.json
  def destroy
    account = @sale_close.account
    @sale_close.destroy
    respond_to do |format|
      AccountPaymentJob.perform_later(current_user.superAdmin.company_type, account.id)
      format.html { redirect_to sale_closes_path, notice: 'Sale Close was successfully Destroyed.' }
      format.json { render :show, status: :ok, location: @sale_close }
      # format.js   { render layout: false }
    end
  end

  def calculate_sale_expense
    from_date = Date.parse(params[:from])
    to_date = Date.parse(params[:to])
    if params[:type].eql?('debit')
      expense_entries = ExpenseEntry.joins(:expense_type).where(created_at: from_date.beginning_of_day..to_date.end_of_day)
      comment_data = expense_entries.group('expense_types.title').having('sum(amount)>0').sum(:amount)
      total_amount = expense_entries.sum(:amount)
    elsif
      # Sale invoices. This used to ask for transaction_type 'sale', which no
      # enum value matches; MySQL compared the integer column with the string
      # as 0 and summed the purchases instead.
      total_amount = Sale.where(kind: 'Sale', created_at: from_date.beginning_of_day..to_date.end_of_day).sum(:total_bill)
      comment_data = "Total Sale From #{from_date&.strftime("%d %B, %Y")} To #{to_date.strftime("%d %B, %Y")}"
    end

    render json: { status: 'success', comment: comment_data, amount: total_amount }
  end

  private

  # Use callbacks to share common setup or constraints between actions.
  def set_loan
    @sale_close = SaleClose.find(params[:id])
  end

  # Never trust parameters from the scary internet, only allow the white list through.
  def sale_close_params
    params.require(:sale_close).permit(:title, :debit, :credit, :balance, :account_id, :comment, :data_from, :data_to, :data_type)
  end

  def set_account
    @accounts = Account.all
  end

  def download_sale_close_pdf_file
    sorted_data
    generate_pdf(@sorted_data.as_json, 'SaleCloses', 'pdf.html', 'A4', false, 'sale_closes/index.pdf.erb')
  end

  def download_sale_close_csv_file
    header_for_csv = %w[Title Credit Debit Balance Account Comment Created_at]
    data_for_csv = get_data_for_sale_close_csv
    generate_csv(data_for_csv, header_for_csv, 'SaleClose')
  end
end
