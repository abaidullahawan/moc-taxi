# frozen_string_literal: true

# Wires the Trial Balance tab onto a ledger index.
#
# The report is not cheap -- half a dozen grouped comparisons against the
# payments table -- so it is only built when that tab is the one being looked
# at, and the rest of the index costs exactly what it did before. Everything
# the tab filters on rides its own ransack key (+tb+), which keeps it clear of
# the search form on the main tab and lets ransack drop blank values for us.
module TrialBalanceTab
  extend ActiveSupport::Concern

  TAB = 'trial-balance'

  included do
    helper_method :trial_balance_tab?
  end

  private

  def trial_balance_tab?
    params[:tab] == TAB
  end

  # +default_range+ is the [from, to] the main tab is already showing, used
  # until the tab's own date picker says otherwise.
  def load_trial_balance(model, default_range:, per_page: 25)
    @trial_balance_q = model.ransack(trial_balance_filters(default_range), search_key: :tb)
    @trial_balance = TrialBalanceReport.new(
      model,
      scope: @trial_balance_q.result,
      params: params,
      per_page: per_page
    )
  end

  def trial_balance_filters(default_range)
    filters = (params[:tb]&.to_unsafe_h || {}).with_indifferent_access
    from, to = default_range
    filters[:created_at_gteq] = filters[:created_at_gteq].presence || from
    filters[:created_at_lteq] = filters[:created_at_lteq].presence || to
    # in_time_zone, not to_datetime: a bare date read with to_datetime is UTC
    # midnight, which lands 5 hours into the day here (Karachi, local storage),
    # so the range lost the first morning and gained the next one.
    filters[:created_at_gteq] = filters[:created_at_gteq].in_time_zone.beginning_of_day if filters[:created_at_gteq].present?
    filters[:created_at_lteq] = filters[:created_at_lteq].in_time_zone.end_of_day if filters[:created_at_lteq].present?
    filters
  end

  # Posts the account payment a flagged line should have posted itself,
  # mirroring the model's own #modify_account_balance. The guards repeat the
  # model's rules rather than trusting the button that got us here.
  def create_missing_payment(record, comment:, fallback:)
    label = "#{record.class.name.underscore.humanize} ##{record.id}"

    unless record.posts_own_account_payment?
      return redirect_back fallback_location: fallback,
                           alert: "#{label} does not post its own payment, so there is nothing to create."
    end

    if Payment.exists?(paymentable: record)
      return redirect_back fallback_location: fallback,
                           alert: "#{label} already has a linked payment."
    end

    payment = Payment.new(paymentable: record, account_id: record.account_id,
                          debit: record.debit.to_f, credit: record.credit.to_f,
                          comment: comment, created_at: record.created_at)

    if payment.save
      redirect_back fallback_location: fallback, notice: "Payment created for #{label}."
    else
      redirect_back fallback_location: fallback,
                    alert: "Could not create payment: #{payment.errors.full_messages.to_sentence}"
    end
  end
end
