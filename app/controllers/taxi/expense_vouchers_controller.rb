# frozen_string_literal: true

# ExpenseVouchers Controller
class Taxi::ExpenseVouchersController < ApplicationController
    before_action :new_edit_index, only: %i[new show index edit create]
    before_action :set_expense_voucher, only: %i[show edit update destroy]
    before_action :check_access
    include PdfCsvGeneralMethod
    include ExpenseVouchersHelper
  
  
    # GET /expense_vouchers
    # GET /expense_vouchers.json
    def index
      @q = ExpenseVoucher.includes(:expense_entry_vouchers, expenses: [expense_entries: :account]).ransack(params[:q])
      download_expenses_pdf_file if params[:pdf].present?
      download_expenses_csv_file if params[:csv].present?
      @options_for_select = ExpenseVoucher.all
      @custom_pagination = params[:limit].present? ? params[:limit] : 25
      @custom_pagination = @pos_setting.custom_pagination['expense_vouchers'] if @pos_setting&.custom_pagination.present? && @pos_setting&.custom_pagination['expense_vouchers'].present?
      @expense_vouchers = @q.result.page(params[:page]).per(@custom_pagination)
      ids = @q.result.distinct&.pluck(:id)
      @expense_payment_total = ExpenseVoucher.where(id: ids).sum(:amount)
      @expense_total = @q.result.sum('expense_entry_vouchers.amount')
    end
  
    # GET /expense_vouchers/1
    # GET /expexpense_vouchersenses/1.json
    def show
      return show_voucher_pdf if params[:pdf].present?
  
      respond_to do |format|
        format.js
      end
    end
  
    # GET /expense_vouchers/new
    def new
      @expense_voucher = ExpenseVoucher.new
      @expense_voucher.expense_entry_vouchers.build
    end
  
    # GET /expense_vouchers/1/edit
    def edit; end
  
    # POST /expense_vouchers
    # POST /expense_vouchers.json
    def create
      @expense_voucher = ExpenseVoucher.new(expense_voucher_params)
      respond_to do |format|
        if @expense_voucher.save
          format.html { redirect_to expense_vouchers_path, notice: 'Expense Voucher was successfully created.' }
          format.json { render :show, status: :created, location: @expense }
        else
          format.html { render :new }
          format.json { render json: @expense.errors, status: :unprocessable_entity }
        end
      end
    end
  
    # PATCH/PUT /expense_vouchers/1
    # PATCH/PUT /expense_vouchers/1.json
    def update
      respond_to do |format|
        if @expense_voucher.update(expense_voucher_params)
          format.html { redirect_to expense_vouchers_path, notice: 'Expense Voucher was successfully updated.' }
          format.json { render :show, status: :ok, location: @expense }
        else
          format.html { render :edit }
          format.json { render json: @expense.errors, status: :unprocessable_entity }
        end
      end
    end
  
    # DELETE /expense_vouchers/1
    # DELETE /expense_vouchers/1.json
    def destroy
      @expense_voucher.destroy
      respond_to do |format|
        format.html { redirect_to expense_vouchers_path, notice: 'Expense Voucher was successfully Deleted.' }
        format.json { render :show, status: :ok, location: @expense }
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
      @q = PaperTrail::Version.where(item_type: 'ExpenseVoucher').order('created_at desc').ransack(params[:q])
      @expense_vouchers_logs = @q.result.page(params[:page])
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
        @q = ExpenseVoucher.includes(expense_entry_vouchers: :expense_type).joins(expense_entry_vouchers: :expense_type).ransack(params[:q])
      else
        @q = ExpenseVoucher.includes(expense_entry_vouchers: :expense_type).joins(expense_entry_vouchers: :expense_type).where(created_at: date_limit).ransack(params[:q])
      end
  
      @exp_type_details = @q.result.group('expense_types.title').sum("expense_entry_vouchers.amount")
      respond_to do |format|
        format.js
      end
    end
    private
  
    # Use callbacks to share common setup or constraints between actions.
    def set_expense_voucher
      @expense_voucher = ExpenseVoucher.find(params[:id])
    end
  
    # Never trust parameters from the scary internet, only allow the white list through.
    def expense_voucher_params
      params.require(:expense_voucher).permit(:amount, :comment, :expense_type_id, :created_at,
                                              expense_entry_vouchers_attributes: %i[id expense_id amount comment
                                                                                    status expense_type_id _destroy],
                                              follow_ups_attributes: %i[id reminder_type task_type priority created_by
                                                                        assigned_to_id date comment followable_id
                                                                        followable_type])
    end
  
    def download_expenses_csv_file
      @sys_user = params[:export].present? ? SysUser.all : @q.result
      header_for_csv = %w[Id Expense_type Expense Remarks Comments Created_at]
      data_for_csv = get_data_for_expense_vouchers_csv
      generate_csv(data_for_csv, header_for_csv, 'ExpenseVoucher')
    end
  
    def download_expenses_pdf_file
      sorted_data
      generate_pdf(@sorted_data.as_json, 'Exense Voucher', 'pdf.html', 'A4', false, 'expense_vouchers/index.pdf.erb')
    end
  
    def new_edit_index
      @expense_types = ExpenseType.all
      @accounts = Account.all
      created_by_ids = current_user&.created_by_ids_list_to_view
      roles_mask = current_user&.allowed_to_view_roles_mask_for
      @users = User.where(roles_mask: roles_mask).where('company_type=? or created_by_id=?', current_user&.company_type,
                                                        created_by_ids)
    end
  
    def show_voucher_pdf
      generate_pdf(@expense_voucher, 'Exense Voucher', 'pdf.html', 'A4', false, 'expense_vouchers/show.pdf.erb')
    end
  end
  