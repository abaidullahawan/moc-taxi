class ExpenseEntriesController < ApplicationController
  include PrefillsTransactionDate
  before_action :check_access
  before_action :set_expense_entry, only: %i[show edit update destroy]
  # :update is in the list because a failed update re-renders _form, which needs
  # both collections for its two selects. Without it a validation failure blew
  # up on nil in the select rather than showing the errors.
  before_action :set_data, only: %i[new edit index update]
  before_action :set_per_page_pagination, only: %i[index]

  # GET /expense_entries
  # GET /expense_entries.json
  def index
    @start_date = DateTime.current.beginning_of_month
    @end_date = DateTime.now
    expense_entries = ExpenseEntry.joins(:expense_type, :account).where(max_amount: nil)

    if params[:q].present?
      @start_date = params[:q][:created_at_gteq] if params[:q][:created_at_gteq].present?
      @end_date = params[:q][:created_at_lteq] if params[:q][:created_at_lteq].present?
      params[:q][:created_at_lteq] = params[:q][:created_at_lteq].to_date.end_of_day if params[:q][:created_at_lteq].present?
      @q = expense_entries.ransack(params[:q])
    else
      @q = expense_entries.where(created_at: @start_date.beginning_of_day..@end_date).ransack(params[:q])
    end
    if @q.result.count.positive?
      @q.sorts = 'id desc' if @q.sorts.empty?
    end
    @expense_entries = @q.result.includes(:expense_type, :account, :expense)
                          .page(params[:page]).per(@custom_pagination)

    @expense_payment = ExpenseEntry.joins(:payment)
                                   .where('expense_entries.id': @expense_entries.pluck(:id))
                                   .group(:id).sum(:debit)
    @expense_payment_total = ExpenseEntry.joins(:payment)
                                         .where('expense_entries.id': @expense_entries.pluck(:id))
                                         .sum(:debit)

    # Totals over the WHOLE filtered result set, for the strip above the table.
    #
    # The old page had no such figures. Its totals row called
    # `@expense_entries.sum(:credit)` on the PAGINATED relation, so it added up
    # the rows on screen while being labelled "Total" — page 2 of a search
    # showed a different "total" from page 1. The per-page figures are still
    # rendered, in the table's own footer, but labelled as such.
    #
    # `@expense_total` used to be assigned here as
    #   ExpenseEntry.where(expense_type_id: @expense_type, account_id: @account, ...)
    # but neither ivar is ever set in this action (@account is assigned in #new
    # only), so it was `where(expense_type_id: nil, account_id: nil)` — it
    # matched nothing, was always 0.0, and no template read it. Replaced rather
    # than kept.
    totals_scope = @q.result
    @summary_count  = totals_scope.count
    @summary_amount = totals_scope.sum(:amount).to_f
    @summary_credit = totals_scope.sum(:credit).to_f
    @summary_debit  = totals_scope.sum(:debit).to_f

    # Per-page figures for the table footer.
    @page_totals = {
      amount: @expense_entries.sum { |e| e.amount.to_f },
      credit: @expense_entries.sum { |e| e.credit.to_f },
      debit: @expense_entries.sum { |e| e.debit.to_f }
    }

    # Trial balance, over the same filters the listing is showing.
    #
    # Built from `trial_balance_scope` rather than from @q.result, because the
    # listing's scope inner-joins expense_type and account and 200 of the 693
    # live rows have neither — 59% of the money booked. Those rows must appear
    # in a trial balance; see ExpenseTrialBalance for the detail.
    @trial_balance_group = params[:tb_group].presence || 'expense_type'
    @trial_balance = V2::Analytics::ExpenseTrialBalance.call(
      scope: trial_balance_scope, group_by: @trial_balance_group
    )
    # The trial balance's drill-down and grouping links rebuild the current
    # query string. params[:q] is unpermitted Parameters, which raises on
    # to_hash inside url_for, so the search is permitted once here rather than
    # in the view.
    @search_params = params[:q].present? ? params[:q].permit!.to_h : {}

    # Trial balance for THIS module: expense_entries against the payments they
    # are supposed to generate.
    #
    # Every entry writes a Payment (ExpenseEntry#modify_account_balance), so
    # the two tables are two records of the same money and must agree. They do
    # not — 200 entries never posted and 67 payments outlived their entry — and
    # nothing else in the app shows it. See the service for the detail.
    @reconciliation = V2::Analytics::ExpensePaymentReconciliation.call(
      scope: trial_balance_scope,
      from_date: @start_date,
      to_date: @end_date
    )

    # The Keepr general-ledger trial balance used to be computed here as well
    # and rendered under the reconciliation. It is gone from this page: it
    # reports on the chart of accounts, which is the accounting module's
    # subject rather than this one's, and two tables headed "trial balance"
    # with unrelated totals on one screen was the confusing part. It still
    # lives at keepr_accounts#trial_balance_keepr.

    if params[:submit_pdf_a4].present?
      if @q.result.count.positive?
        @q.sorts = 'id desc' if @q.sorts.empty?
      end
      @expense_entries = @q.result
      print_pdf('Day-Out', 'pdf.html', 'A4')
    end
    if params[:submit_pdf_a8].present?
      if @q.result.count > 0
        @q.sorts = 'id desc' if @q.sorts.empty?
      end
      @expense_entries = @q.result
      print_pdf('Day-Out', 'pdf.html', 'A8', true)
    end
    export_file if params[:export_data].present?
  end

  def show; end
  def edit; end

  def new
    @account = current_user.user_account
    @expense_entry = ExpenseEntry.new
    apply_transaction_date_to(@expense_entry)
  end

  def create
    @expense_entry = ExpenseEntry.new(expense_entry_params)

    if @expense_entry.save
      redirect_to @expense_entry, notice: 'Expense entry was successfully created.'
    else
      render :new
    end
  end

  def update
    if @expense_entry.update(expense_entry_params)
      AccountPaymentJob.perform_later(current_user.superAdmin.company_type, @expense_entry.account_id)
      respond_to do |format|
        format.html { redirect_to expense_entries_path, notice: 'Expense entry was successfully updated.' }
        # The dialog form posts remotely (crm_scaffold.js's initRemoteForms), so
        # the list it was opened from stays put and the row is repainted in
        # place rather than the whole page reloading.
        format.js { @saved = true; render :update, layout: false }
      end
    else
      respond_to do |format|
        format.html { render :edit }
        format.js   { @saved = false; render :update, layout: false }
      end
    end
  end

  def destroy
    # shared/_crm_row_action.js.erb reads @model_object to find the row to
    # remove, the same as every converted module's destroy.
    @model_object = @expense_entry
    @expense_entry.destroy
    AccountPaymentJob.perform_later(current_user.superAdmin.company_type, @expense_entry.account_id)
    flash.now[:notice] = 'Expense entry was successfully deleted.'
    respond_to do |format|
      format.html { redirect_to expense_entries_url, notice: flash.now[:notice] }
      format.json { head :no_content }
      format.js   { render layout: false }
    end
  end

  def view_history
    @start_date = Date.today.beginning_of_month
    @end_date = Date.today.end_of_month
    if params[:q].present?
      @start_date = params[:q][:created_at_gteq] if params[:q][:created_at_gteq].present?
      @end_date = params[:q][:created_at_lteq] if params[:q][:created_at_lteq].present?
      @item_id = params[:q][:item_id_eq] if params[:q][:item_id_eq].present?
      params[:q][:created_at_lteq] = params[:q][:created_at_lteq].to_date.end_of_day if params[:q][:created_at_lteq].present?
    end
    @event = %w[create update destroy]
    @q = PaperTrail::Version.where(item_type: 'ExpenseEntry').order('created_at desc').ransack(params[:q])
    @expense_logs = @q.result.page(params[:page])

    # Name and account for the rows on this page, looked up once each.
    #
    # The old partial did `User.find_by(id: log.whodunnit)` AND
    # `ExpenseEntry.find_by(id: log.item_id)&.account&.title` inside the row
    # loop — two queries per row, so a 25-row page of history fired 50 of them,
    # and the account lookup returned nil for every destroyed record.
    @user_list = User.where(id: @expense_logs.map(&:whodunnit).compact_blank.uniq)
                     .pluck(:id, :name).to_h
    @entry_accounts = ExpenseEntry.where(id: @expense_logs.map(&:item_id).compact.uniq)
                                  .joins(:account).pluck(:id, 'accounts.title').to_h
    # For a destroyed entry there is no record left to join, so the pane falls
    # back to the account_id in the changeset and names it from here.
    @accounts_by_id = Account.pluck(:id, :title).to_h

    respond_to(&:js)
  end

  private

  def set_expense_entry
    @expense_entry = ExpenseEntry.find(params[:id])
  end

  def expense_entry_params
    params.require(:expense_entry).permit(:amount, :expense_id, :expense_type_id, :account_id, :comment, :status, :supplier_id)
  end

  def set_data
    @expense_types = ExpenseType.all
    @accounts = Account.all
  end

  # The listing's filters applied to a scope that does NOT inner-join
  # expense_type / account.
  #
  # #index builds its relation from `ExpenseEntry.joins(:expense_type,
  # :account)`, which drops every row missing either. That is defensible for a
  # listing whose columns are those two associations; it is not defensible for
  # a trial balance, which has to add up to the whole set or it proves nothing.
  # So the same Ransack query and the same default date window are re-applied
  # here over the bare table.
  #
  # `max_amount: nil` is kept — a capped row has had its figure moved into
  # max_amount and its live column zeroed (see ExpenseEntry#create_max_expense),
  # so including it would add a 0.00 head that represents money deliberately
  # held back from the ledger.
  def trial_balance_scope
    base = ExpenseEntry.where(max_amount: nil)

    if params[:q].present?
      base.ransack(params[:q]).result
    else
      base.where(created_at: @start_date.beginning_of_day..@end_date).ransack.result
    end
  end

  def export_file
    @data = ExpenseEntry.all.first(10)
    headers = ['id', 'amount', 'expense_id', 'expense_type_id', 'account_id', 'comment', 'created_at']
    file = CSV.generate(headers: true) do |csv|
      csv << headers
      @data.each do |d|
        csv << d.as_json.values_at(*headers)
      end
    end
    send_data file, type: 'text/csv; charset=utf-8; header=present', disposition: 'attachment; filename=expense_entries.csv'
  end
end
