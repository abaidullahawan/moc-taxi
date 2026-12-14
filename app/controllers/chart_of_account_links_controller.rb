class ChartOfAccountLinksController < ApplicationController
  before_action :check_access
  before_action :set_chart_of_account_link, only: [:edit, :update, :destroy]
  before_action :set_chart_of_accounts, only: [:index, :edit, :update, :destroy]

  
  def index
    @q = ChartOfAccountLink.ransack(params[:q])
    @chart_of_account_links = @q.result.page(params[:page]).order(:chart_of_account_id)
    
    @sys_users_credit = SysUser.joins(:ledger_books,:chart_of_account_links).where('chart_of_account_links.id': @q.result.ids).sum(:credit)
    @sys_users_debit = SysUser.joins(:ledger_books,:chart_of_account_links).where('chart_of_account_links.id': @q.result.ids).sum(:debit)
    @sys_users_balance = SysUser.joins(:chart_of_account_links).where('chart_of_account_links.id': @q.result.ids).sum(:balance)

    @staff_credit = Staff.joins(:staff_ledger_books,:chart_of_account_links).where('chart_of_account_links.id': @q.result.ids).sum(:credit)
    @staff_debit = Staff.joins(:staff_ledger_books,:chart_of_account_links).where('chart_of_account_links.id': @q.result.ids).sum(:debit)
    @staff_balance = Staff.joins(:chart_of_account_links).where('chart_of_account_links.id': @q.result.ids).sum(:balance)

    @expense_debit = ExpenseEntry.joins(expense_type: :chart_of_account_links).where('chart_of_account_links.id': @q.result.ids).sum(:amount)
    @expense_credit = ExpenseEntry.joins(expense_type: :chart_of_account_links).where('chart_of_account_links.id': @q.result.ids).sum(:credit)
    @expense_balance = @expense_credit - @expense_debit

    @total_credit = @sys_users_credit + @staff_credit + @expense_credit
    @total_debit = @sys_users_debit + @staff_debit + @expense_debit
    @total_balance = @sys_users_balance + @staff_balance + @expense_balance
    
    sys_users_list = SysUser.left_outer_joins(:chart_of_account_links).includes(:user_type).where(chart_of_account_links: { id: nil })
    @sys_users_by_type = sys_users_list.group_by(&:user_type)

    # @sys_users = SysUser.left_outer_joins(:chart_of_account_links).where(chart_of_account_links: { id: nil })
    @staffs = Staff.left_outer_joins(:chart_of_account_links).where(chart_of_account_links: { id: nil })

    @expense_types = ExpenseType.left_outer_joins(:chart_of_account_links).where(chart_of_account_links: { id: nil })
    @items = Item.left_outer_joins(:chart_of_account_links).where(chart_of_account_links: { id: nil })
    @products = Product.left_outer_joins(:chart_of_account_links).where(chart_of_account_links: { id: nil })
  

  end

  def add_chart_of_account_link
    user_class = params[:type].constantize
    user = user_class.find(params[:id])
    coa = ChartOfAccount.find(params[:parent])

    if coa && user
      ChartOfAccountLink.create(chartable: user, chart_of_account: coa)
    end

    redirect_to chart_of_account_links_path
  end

  def edit
  end

  def update
    if @chart_of_account_link.update(chart_of_account_link_params)
      redirect_to chart_of_account_links_path, notice: 'Chart of Account Link was successfully updated.'
    else
      render :edit
    end
  end

  def destroy
    @chart_of_account_link.destroy
    respond_to do |format|
      format.html { redirect_to chart_of_account_links_url, notice: 'Chart of account link was successfully deleted.' }
      format.json { head :no_content }
    end
  end

  private

  def set_chart_of_account_link
    @chart_of_account_link = ChartOfAccountLink.find(params[:id])
  end

  def set_chart_of_accounts
    @chart_of_accounts = ChartOfAccount.all
  end

  def chart_of_account_link_params
    params.require(:chart_of_account_link).permit(:chartable_id, :chartable_type, :chart_of_account_id)
  end
end
