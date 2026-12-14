class MaxPermitsController < ApplicationController
  def index
    @expenses = ExpenseEntry.where.not(max_amount: nil, max_credit: nil)
    @ledger_books = LedgerBook.where.not(max_credit: nil, max_debit: nil)
    @payments = Payment.where.not(max_credit: nil, max_debit: nil)
  end

  def show
    ledger_book_update if params[:table].eql?('LedgerBook')
    expense_entry_update if params[:table].eql?('ExpenseEntry')
    payment_update if params[:table].eql?('Payment')
    redirect_to max_permits_path
  end

  def ledger_book_update
    ledger_book = params[:table].constantize.find(params[:id])
    if params[:delete].present?
      ledger_book.destroy
      flash[:alert] = "#{params[:table]} successfully rejected."
    else
      balance = SysUser.find_by_id(ledger_book.sys_user_id)&.balance.to_f
      balance = (balance.to_i + ledger_book.max_credit.to_i) - ledger_book.max_debit.to_i
      ledger_book.update(credit: ledger_book.max_credit, max_credit: nil,
                         debit: ledger_book.max_debit, max_debit: nil, balance: balance, created_at: DateTime.now,
                         updated_at: DateTime.now)
      ledger_book.modify_account_balance
      flash[:notice] = "#{params[:table]} successfully approved."
    end
  end

  def expense_entry_update
    expense_entry = params[:table].constantize.find(params[:id])
    if params[:delete].present?
      expense_entry.destroy
      flash[:alert] = "#{params[:table]} successfully rejected."
    else
      # `expense` is `belongs_to :expense, optional: true`, so an entry legally
      # has none — and these two lines called `.expense.update_columns` on it
      # unguarded, raising NoMethodError on nil AFTER the entry had already been
      # updated. The approval half-completed: max_amount was cleared and the
      # amount posted, but the request 500'd, so the operator saw a crash page
      # and no confirmation for a change that had in fact gone through.
      #
      # The rollup on the parent Expense is skipped when there is no parent;
      # the entry's own figures and the account balance are unaffected.
      parent = expense_entry.expense
      if expense_entry.max_amount.present?
        expense_entry.update_columns(amount: expense_entry.max_amount, max_amount: nil)
        parent&.update_columns(expense: parent.expense.to_f + expense_entry.amount.to_f)
        expense_entry.modify_account_balance
      else
        expense_entry.update_columns(credit: expense_entry.max_credit, max_credit: nil)
        parent&.update_columns(credit: parent.credit.to_f + expense_entry.credit.to_f)
        expense_entry.modify_account_balance
      end
      PaymentBalanceJob.set(wait: 1.minutes).perform_later(current_user.superAdmin.company_type)
      flash[:notice] = "#{params[:table]} successfully approved."
    end
  end

  def payment_update
    payment = params[:table].constantize.find(params[:id])
    if params[:delete].present?
      payment.destroy
    else
      payment.update(credit: payment.max_credit, max_credit: nil,
                     debit: payment.max_debit, max_debit: nil, created_at: DateTime.now,
                     updated_at: DateTime.now)
      payment.modify_account_balance
    end
  end
end
