# frozen_string_literal: true

# ExpenseEntryVouchers Controller
class ExpenseEntryVouchersController < ApplicationController
  before_action :set_expense_entry_voucher, only: %i[show edit update destroy]
  before_action :set_expense_type, only: %i[show new edit create index]
  before_action :set_form_expense_vouchers, only: %i[new edit create update]
  before_action :set_per_page_pagination, only: %i[index]
  before_action :check_access

  # GET /expense_entry_voucher
  # GET /expense_entries.json
  def index
    @q = ExpenseEntryVoucher.ransack(params[:q])
    scope = @q.result.includes(:expense_type, :expense_voucher)

    # The old template printed @expense_payment_total and @expense_total in its
    # totals row, and neither was ever assigned — both cells rendered "0.0" on
    # every request. They are computed here, and split the way the table now
    # reads: credit and debit are separate columns on this model.
    @summary_total  = scope.sum(:amount).to_f
    @summary_credit = scope.sum(:credit).to_f
    @summary_debit  = scope.sum(:debit).to_f
    @summary_count  = scope.count

    # The vouchers offered in the filter's "Voucher" picker — only those that
    # actually have entries, so the list cannot offer a choice that matches
    # nothing.
    @expense_vouchers = ExpenseVoucher.where(id: ExpenseEntryVoucher.select(:expense_voucher_id))
                                      .order(created_at: :desc)

    @expense_entry_vouchers = scope.order(created_at: :desc)
                                   .page(params[:page]).per(@custom_pagination)

    # Totals for the rows on THIS page, so the table's footer says what it is
    # adding up rather than silently mixing page and result-set figures.
    @page_totals = {
      amount: @expense_entry_vouchers.sum { |r| r.amount.to_f },
      credit: @expense_entry_vouchers.sum { |r| r.credit.to_f },
      debit: @expense_entry_vouchers.sum { |r| r.debit.to_f }
    }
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
    # Was `expense_entry_params` — a method that does not exist on this
    # controller, so every create raised NameError before it reached the model.
    @expense_entry_voucher = ExpenseEntryVoucher.new(expense_entry_voucher_params)
    respond_to do |format|
      if @expense_entry_voucher.save
        format.html { redirect_to expense_entry_vouchers_path, notice: 'Voucher entry was successfully created.' }
        # Was `location: @expense_entry` — another undefined name.
        format.json { render :show, status: :created, location: @expense_entry_voucher }
        format.js   { @saved = true; render :update, layout: false }
      else
        format.html { render :new }
        format.json { render json: @expense_entry_voucher.errors, status: :unprocessable_entity }
        format.js   { @saved = false; render :update, layout: false }
      end
    end
  end

  # PATCH/PUT /expense_entry_vouchers/1
  # PATCH/PUT /expense_entry_vouchers/1.json
  def update
    respond_to do |format|
      if @expense_entry_voucher.update(expense_entry_voucher_params)
        format.html { redirect_to expense_entry_vouchers_path, notice: 'Voucher entry was successfully updated.' }
        format.json { render :show, status: :ok, location: @expense_entry_voucher }
        # The dialog form posts remotely (crm_scaffold.js's initRemoteForms), so
        # the list it was opened from stays put and the row is repainted in
        # place rather than the whole page reloading.
        format.js   { @saved = true; render :update, layout: false }
      else
        format.html { render :edit }
        format.json { render json: @expense_entry_voucher.errors, status: :unprocessable_entity }
        format.js   { @saved = false; render :update, layout: false }
      end
    end
  end

  # DELETE /expense_entry_vouchers/1
  # DELETE /expense_entry_vouchers/1.json
  def destroy
    # shared/_crm_row_action.js.erb reads @model_object to find the row to
    # remove, the same as every converted module's destroy.
    @model_object = @expense_entry_voucher
    @expense_entry_voucher.destroy
    flash.now[:notice] = 'Voucher entry was successfully deleted.'
    respond_to do |format|
      # Was `redirect_to expense_entry_voucher_url` — the singular helper with
      # no argument, which raises on a non-XHR delete. The list is where the
      # action was invoked from and is where it belongs.
      format.html { redirect_to expense_entry_vouchers_path, notice: flash.now[:notice] }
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

    # Was `.count("expense_entry_vouchers.amount")` — COUNT, not SUM, so the
    # chart was plotting how many entries each type had while its legend and
    # its title both said "Total". Two expense types with one ₨100,000 entry
    # each and one with fifty ₨10 entries came out as 1, 1 and 50.
    #
    # The join fans each voucher out once per entry, which is exactly the
    # granularity being summed — one row per entry, added up by its type.
    @exp_type_details = @q.result.group('expense_types.title')
                          .sum('expense_entry_vouchers.amount')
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

  # The parent vouchers offered by the form's Voucher select. The form used to
  # ask for expense_voucher_id as a number_field — the primary key, typed from
  # memory — so this is what turns that into a picker. Newest first, since an
  # entry is almost always being booked against a recent voucher.
  def set_form_expense_vouchers
    @form_expense_vouchers = ExpenseVoucher.order(created_at: :desc).limit(500)
  end

  # Only allow a list of trusted parameters through.
  def expense_entry_voucher_params
    params.require(:expense_entry_voucher).permit(:amount, :expense_voucher_id, :expense_type_id, :comment, :status,
                                          :expenseable_type, :expenseable_id)
  end
end
