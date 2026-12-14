class Salary < ApplicationRecord
  belongs_to :staff
  enum paid_to: %i[Staff]
  enum payment_type: %i[Salary Advance Loan]
  has_many :payment, as: :paymentable
  has_one :staff_ledger_book, dependent: :destroy
  belongs_to :account
  validates :staff_id, presence: true

  after_create :modify_account_and_balance
  after_create :create_total_balance
  after_update :update_total_balance
  before_update :update_account_and_balance
  # prepend: runs before has_one's dependent destroy, so the ledger line is
  # still there to say what this payment booked (#amount_on_books).
  before_destroy :destroy_account_and_balance, prepend: true

  after_save :refresh_staff_advance_amount
  after_destroy :refresh_staff_advance_amount

  has_paper_trail ignore: [:updated_at]

  # SQL twin of #booked_amount, for totals over many payments.
  BOOKED_AMOUNT_SQL = "CASE WHEN salaries.payment_type = #{payment_types['Salary']} " \
                      'THEN COALESCE(salaries.paid_salary, 0) ' \
                      'ELSE COALESCE(salaries.advance, 0) + COALESCE(salaries.paid_salary, 0) END'

  # What a payment books: the debit on the staff member's ledger line and on
  # the paying account.
  #
  # A Salary's `advance` is the advance it deducts. That advance was booked
  # when it was paid out (as an Advance), so the Salary books only the cash
  # handed over now, paid_salary. Pay Salary used to book advance + paid_salary
  # (the full monthly salary), taking the advance out of the account and the
  # staff ledger a second time. An Advance or a Loan books its amount, which
  # its forms put in `advance`.
  def self.booked_amount_for(payment_type, advance, paid_salary)
    payment_type.to_s == 'Salary' ? paid_salary.to_f : advance.to_f + paid_salary.to_f
  end

  def self.booked_amount_sql
    Arel.sql(BOOKED_AMOUNT_SQL)
  end

  # Advance money paid out: the `advance` of every payment except a Salary,
  # where it is the advance the salary deducted (already counted on the
  # Advance that paid it). Reports summed `advance` over every row, so a Pay
  # Salary's deducted advance showed up under Advance a second time.
  ADVANCE_PAID_SQL = "CASE WHEN salaries.payment_type = #{payment_types['Salary']} " \
                     'THEN 0 ELSE COALESCE(salaries.advance, 0) END'

  def self.advance_paid_sql
    Arel.sql(ADVANCE_PAID_SQL)
  end

  # The advance a staff member still has to have deducted from a salary: the
  # Advance and Loan payments made after their last Salary (a salary settles
  # the advances before it), within the month of +at+ -- the month window the
  # app always used for this figure.
  def self.advance_outstanding(staff_id, at)
    rows = where(staff_id: staff_id)
    last_salary_id = rows.where(payment_type: :Salary).maximum(:id)
    open = rows.where(payment_type: %i[Advance Loan]).where(created_at: at.all_month)
    open = open.where('salaries.id > ?', last_salary_id) if last_salary_id
    open.sum(:advance)
  end

  def booked_amount
    self.class.booked_amount_for(payment_type, advance, paid_salary)
  end

  # What the books hold for this payment now, before an edit or a delete: its
  # ledger line's debit. A Salary saved before booked_amount_for changed
  # carries advance + paid_salary there, so reversing it by the line undoes
  # what was actually booked.
  def amount_on_books
    line = staff_ledger_book
    return line.debit.to_f if line

    self.class.booked_amount_for(payment_type_was, advance_was, paid_salary_was)
  end

  def create_total_balance
    StaffLedgerBook.create(salary_id:self.id,staff_id: self.staff.id,debit: booked_amount,balance:self.staff.balance,created_at: self.created_at)
  end

  def update_total_balance
    self.staff_ledger_book.update(salary_id:self.id,staff_id: self.staff.id,debit: booked_amount,balance: self.staff_ledger_book.balance.to_f-(self.staff_ledger_book.debit.to_f+booked_amount)) if self.staff_ledger_book.present?
  end

  # staff.advance_amount is what Pay Salary offers to deduct. It used to be
  # kept by two callbacks that undid each other: a new Salary zeroed it
  # (after_create), then update_advance (after_save, which runs after
  # after_create) added the salary's deducted advance straight back, so the
  # next Pay Salary deducted it again. The controller then reset it from a
  # month total that also counted the advances salaries had settled.
  def refresh_staff_advance_amount
    return unless staff

    outstanding = self.class.advance_outstanding(staff_id, created_at || Time.current)
    staff.update(advance_amount: outstanding)
    return if destroyed?

    # A Salary keeps the advance it settled: salaries/_form's recalculation
    # on edit subtracts it.
    update_columns(advance_due_till_this_transaction: self.Salary? ? advance.to_i : outstanding)
  end

  def modify_account_and_balance
    total_paid = booked_amount
    staff_name = ""
    if self.staff_id?
      self.staff.balance.present? ?   balance=self.staff.balance-total_paid : balance=0
      self.staff.wage_debit.present? ?   wage_debit=self.staff.wage_debit-total_paid : wage_debit=0
      staff_name=self.staff.full_name
      if self.payment_type=="Loan"
        self.staff.update(balance: balance)
        if self.account_id?
          self.payment.create(account_id: self.account_id,debit:total_paid.to_i,comment: "Loan/pashgyi To "+staff_name)
        end
      else
        self.staff.update(balance: balance,wage_debit: wage_debit)
        if self.account_id?
          self.payment.create(account_id: self.account_id,debit:total_paid.to_i,comment: "Salary/Advance To "+staff_name)
        end
      end
    end
  end

  def update_account_and_balance
    total_paid = booked_amount
    total_paid_was = amount_on_books

    if self.account_id?
      if total_paid_was>total_paid
        if self.payment.present?
          total_balance =self.payment.first.amount.to_f+total_paid
        end
      else
        if self.payment.present?
          total_balance =self.payment.first.amount.to_f-total_paid+total_paid_was
        end
      end
      self.payment.update(debit: total_paid.to_i,amount: total_balance,comment: "Edited Salary/Advance")

      account = Payment.where(account_id: self.account_id)
      balance = account.select('SUM(debit) as sum_debit','SUM(credit) as sum_credit','SUM(credit)-SUM(debit) as mean_sum').first.mean_sum
      account.order('id desc').first(50).each do |lb|
        if lb.amount!=balance
          lb.amount=balance
          lb.save!
        end
        balance = balance.to_f+(lb.debit.to_f-lb.credit.to_f)
      end

      if self.payment.present?
         self.payment.first.account.update(amount: balance)
      end
    end
    if self.staff_id?
      total_balance =total_paid_was-total_paid
      self.staff.balance.present? ? balance=self.staff.balance+(total_balance) : balance=0
      self.staff.wage_debit.present? ? wage_debit=self.staff.wage_debit+(total_balance) : wage_debit=0
      self.staff.update(balance: balance,wage_debit: wage_debit)
    end
  end

  def destroy_account_and_balance
    amount = self.payment.present? ? self.payment.first.amount : 0
    total_paid = amount_on_books
    total_balance =amount+total_paid
    if self.account_id?
      self.payment.update(debit:0,credit:0,amount:total_balance,comment: "Destory Salary/Advance")
    end
    if self.staff_id?
      self.staff.balance.present? ? balance=self.staff.balance+total_paid : balance=0
      self.staff.wage_debit.present? ? wage_debit=self.staff.wage_debit+total_paid : wage_debit=0
      self.staff.update(balance: balance,wage_debit: wage_debit)
    end
  end

end
