# frozen_string_literal: true

# Monthly subscription billing ledger for a tenant — System Operator only.
# Each row is a month's bill (charge due) carrying its installment payments;
# supports full, partial and multi-installment payments. Nested under a
# subscription.
class SystemOperator::SubscriptionPaymentsController < ApplicationController
  before_action :require_system_operator
  before_action :set_subscription
  before_action :set_payment, only: %i[mark_paid remove_payment destroy]

  # GET /system_operator/subscriptions/:subscription_id/payments
  def index
    bills = @subscription.subscription_payments.order(period: :desc).to_a
    @all_payments = bills # full set for summary cards
    # 25 rather than 10: the per-page select offers 25/50/100/250/500 app-wide,
    # and a default outside that list renders the control with nothing selected.
    @per = (params[:limit].presence || 25).to_i
    @tab = %w[ledger history].include?(params[:tab]) ? params[:tab] : 'ledger'

    @status        = %w[all paid partial unpaid].include?(params[:status]) ? params[:status] : 'all'
    @paid_count    = bills.count(&:paid?)
    @partial_count = bills.count(&:partial?)
    @unpaid_count  = bills.count(&:unpaid?)

    ledger =
      case @status
      when 'paid'    then bills.select(&:paid?)
      when 'partial' then bills.select(&:partial?)
      when 'unpaid'  then bills.select(&:unpaid?)
      else bills
      end

    history = bills.flat_map { |b| b.log.each_with_index.map { |e, i| [b, e, i] } }
                   .sort_by { |(_b, e, _i)| e['on'].to_s }.reverse
    @history_total = history.size

    # Payment-history search (by month / method / reference).
    @hq = params[:hq].to_s.strip
    if @hq.present?
      hql = @hq.downcase
      history = history.select do |bill, entry, _i|
        bill.month_label.to_s.downcase.include?(hql) ||
          entry['method'].to_s.downcase.include?(hql) ||
          entry['reference'].to_s.downcase.include?(hql)
      end
    end

    # The page param applies to whichever tab is active (carried in ?tab=).
    @payments = Kaminari.paginate_array(ledger).page(@tab == 'history' ? 1 : params[:page]).per(@per)
    @history  = Kaminari.paginate_array(history).page(@tab == 'history' ? params[:page] : 1).per(@per)
  end

  # POST .../payments  — add a billing month (charge due)
  def create
    bill = @subscription.subscription_payments.new(amount: params.dig(:subscription_payment, :amount).presence || @subscription.amount)
    bill.period = normalize_period(params.dig(:subscription_payment, :period))
    if bill.save
      redirect_to ledger_path, notice: "Added bill for #{bill.month_label} (#{number(bill.amount)} due)."
    else
      redirect_to ledger_path, alert: bill.errors.full_messages.join(', ')
    end
  end

  # POST .../payments/record_payment  — record a (possibly partial) payment
  # against a chosen month. Creates the bill if that month has none yet.
  def record_payment
    bill = find_or_build_bill_for_payment
    return redirect_to ledger_path, alert: 'Select a billing month.' unless bill

    # Don't let a payment exceed what's still owed — that would report more
    # collected than was ever invoiced.
    if params[:amount].to_f > bill.balance
      return redirect_to ledger_path,
                         alert: "#{bill.month_label} only has #{number(bill.balance)} outstanding — " \
                                "cannot record #{number(params[:amount].to_f)}."
    end

    if bill.add_payment!(amount: params[:amount], on: params[:paid_on], method: params[:payment_method], reference: params[:reference])
      msg = bill.paid? ? "fully paid" : "#{number(bill.amount_paid)} of #{number(bill.amount)} paid, #{number(bill.balance)} due"
      redirect_to ledger_path, notice: "#{bill.month_label}: #{msg}."
    else
      redirect_to ledger_path, alert: 'Enter a payment amount greater than 0.'
    end
  end

  # PATCH .../payments/:id/mark_paid — settle the remaining balance in one go
  def mark_paid
    if @payment.balance.positive?
      @payment.settle!(method: params[:payment_method], reference: params[:reference])
      redirect_to ledger_path, notice: "#{@payment.month_label} settled in full."
    else
      redirect_to ledger_path, notice: "#{@payment.month_label} is already paid."
    end
  end

  # DELETE .../payments/:id/remove_payment?idx=N — undo one installment
  def remove_payment
    @payment.remove_payment!(params[:idx].to_i)
    redirect_to ledger_path, notice: "Payment removed from #{@payment.month_label}."
  end

  # DELETE .../payments/:id — remove the whole month's bill
  def destroy
    label = @payment.month_label
    @payment.destroy
    redirect_to ledger_path, notice: "#{label} bill removed."
  end

  private

  def require_system_operator
    return if current_user&.system_operator? || current_user&.developer?

    redirect_to root_path, alert: 'You are not authorized to manage subscription payments.'
  end

  def set_subscription
    @subscription = Subscription.find(params[:subscription_id])
  end

  def set_payment
    @payment = @subscription.subscription_payments.find(params[:id])
  end

  def ledger_path
    system_operator_subscription_payments_path(@subscription)
  end

  def number(value)
    helpers.number_with_delimiter(value)
  end

  # The payment form either targets an existing bill (payment_id) or a month.
  def find_or_build_bill_for_payment
    if params[:payment_id].present?
      @subscription.subscription_payments.find_by(id: params[:payment_id])
    elsif (period = normalize_period(params[:period]))
      @subscription.subscription_payments.find_or_create_by(period: period) { |b| b.amount = @subscription.amount || 0 }
    end
  end

  # Accepts a month input ("2026-08") or a full date and normalizes to the 1st.
  def normalize_period(raw)
    return nil if raw.blank?
    str = raw.to_s.strip
    str = "#{str}-01" if str.match?(/\A\d{4}-\d{2}\z/)
    Date.parse(str).beginning_of_month
  rescue ArgumentError
    nil
  end
end
