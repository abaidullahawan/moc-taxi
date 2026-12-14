# frozen_string_literal: true

# ExpenseEntryVouchers Controller
class Taxi::ExpenseEntryVouchersController < ApplicationController
    before_action :set_expense_entry_voucher, only: %i[show edit update destroy]
    before_action :set_expense_type, only: %i[show new edit create index]
    before_action :check_access
    
    # GET /expense_entry_voucher
    # GET /expense_entries.json
    def index
      @q = ExpenseEntryVoucher.ransack(params[:q])
      @expense_entry_vouchers = @q.result.page(params[:page])
    end
  
    # GET /expense_entry_vouchers/1
    # GET /expense_entry_vouchers/1.json
    def show
    end
  
    # GET /expense_entry_vouchers/new
    def new
      @expense_entry = ExpenseEntry.new
    end
  
    # GET /expense_entry_vouchers/1/edit
    def edit; end
  
    # POST /expense_entry_vouchers
    # POST /expense_entry_vouchers.json
    def create
      @expense_entry_voucher = ExpenseEntryVoucher.new(expense_entry_params)
      respond_to do |format|
        if @expense_entry_voucher.save
          format.html { redirect_to @expense_entry_voucher, notice: 'Expense Entry Voucher was successfully created.' }
          format.json { render :show, status: :created, location: @expense_entry }
        else
          format.html { render :new }
          format.json { render json: @expense_entry_voucher.errors, status: :unprocessable_entity }
        end
      end
    end
  
    # PATCH/PUT /expense_entry_vouchers/1
    # PATCH/PUT /expense_entry_vouchers/1.json
    def update
      respond_to do |format|
        if @expense_entry_voucher.update(expense_entry_voucher_params)
          format.html { redirect_to expense_entry_vouchers_path, notice: 'Expense entry was successfully updated.' }
          format.json { render :show, status: :ok, location: @expense_entry_voucher }
        else
          format.html { render :edit }
          format.json { render json: @expense_entry_voucher.errors, status: :unprocessable_entity }
        end
      end
    end
  
    # DELETE /expense_entry_vouchers/1
    # DELETE /expense_entry_vouchers/1.json
    def destroy
      @expense_entry_voucher.destroy
      respond_to do |format|
        format.html { redirect_to expense_entry_voucher_url, notice: 'Expense entry Voucher was successfully destroyed.' }
        format.json { head :no_content }
        format.js   { render layout: false }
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
        @q = ExpenseVoucher.includes(expense_entry_vouchers: :expense_type).joins(expense_entry_vouchers: :expense_type).ransack(params[:q])
      else
        @q = ExpenseVoucher.includes(expense_entry_vouchers: :expense_type).joins(expense_entry_vouchers: :expense_type).where(created_at: date_limit).ransack(params[:q])
      end
  
      @exp_type_details = @q.result.group('expense_types.title').count("expense_entry_vouchers.amount")
      respond_to do |format|
        format.js
      end
    end
  
    private
  
    # Use callbacks to share common setup or constraints between actions.
    def set_expense_entry_voucher
      @expense_entry_voucher = ExpenseEntryVoucher.find(params[:id])
    end
  
    def set_expense_type
      @expense_types = ExpenseType.all
    end
  
    # Only allow a list of trusted parameters through.
    def expense_entry_voucher_params
      params.require(:expense_entry_voucher).permit(:amount, :expense_voucher_id, :expense_type_id, :comment, :status,
                                            :expenseable_type, :expenseable_id)
    end
  end
  