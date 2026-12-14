# frozen_string_literal: true

# What the taxi sale and sale-return screens do beyond the shared voucher
# controllers: a sale's trip dates come from its lines' expiry dates, and its
# deposits ("Add Deposit" ledger rows, VoucherDeposits) can be corrected on the
# edit form and are totalled on the list.
module TaxiVoucherExtras
  extend ActiveSupport::Concern
  include DepositsForVoucher

  included do
    before_action :prepare_taxi_sale_other_payment_ledgers_for_form, only: %i[edit update]
  end

  def index
    super
    load_taxi_sale_other_payment_index_data! unless performed?
  end

  private

  def stamp_new_voucher(record)
    super
    assign_taxi_trip_dates_from_products!(record)
  end

  def after_voucher_create(record)
    super
    persist_taxi_trip_dates_from_products!(record)
  end

  def after_voucher_update(record, snapshot)
    super
    persist_taxi_trip_dates_from_products!(record)
    apply_taxi_sale_other_ledger_updates_and_resync_amount!
  end

  # ---- trip dates ------------------------------------------------------
  def assign_taxi_trip_dates_from_products!(record)
    expiry_dates = ordered_taxi_product_expiry_dates(record)
    return if expiry_dates.empty?

    record.start_date = expiry_dates.first
    record.end_date   = expiry_dates.last
  end

  def persist_taxi_trip_dates_from_products!(record)
    items = record.public_send(line_items_assoc)
                  .where.not(expiry_date: nil)
                  .where.not(purchase_sale_type: SaleItem.purchase_sale_types[:Return_type])
                  .order(:id)
    return if items.empty?

    start_at = items.first.expiry_date
    end_at   = items.last.expiry_date
    return if record.start_date == start_at && record.end_date == end_at

    record.update_columns(start_date: start_at, end_date: end_at)
  end

  def ordered_taxi_product_expiry_dates(record)
    from_params = expiry_dates_from_nested_item_params
    return from_params if from_params.any?

    record.public_send(line_items_assoc).reject do |item|
      item.marked_for_destruction? || item.purchase_sale_type == 'Return_type' || item.expiry_date.blank?
    end.map(&:expiry_date)
  end

  def expiry_dates_from_nested_item_params
    items_attrs = params.dig(@param_key, line_items_attributes_key)
    return [] if items_attrs.blank?

    items_attrs = items_attrs.to_unsafe_h if items_attrs.respond_to?(:to_unsafe_h)
    items_attrs.sort_by { |key, _| key.to_s }.filter_map do |_, attrs|
      raw = attrs.respond_to?(:to_unsafe_h) ? attrs.to_unsafe_h : attrs
      raw = raw.stringify_keys
      next if ActiveModel::Type::Boolean.new.cast(raw['_destroy'])
      next if raw['purchase_sale_type'] == 'Return_type'

      parse_nested_item_expiry_date(raw)
    end.compact
  end

  def parse_nested_item_expiry_date(attrs)
    return Time.zone.parse(attrs['expiry_date'].to_s) if attrs['expiry_date'].present?

    year = attrs['expiry_date(1i)']
    return nil if year.blank?

    Time.zone.local(
      year.to_i,
      (attrs['expiry_date(2i)'] || 1).to_i,
      (attrs['expiry_date(3i)'] || 1).to_i,
      (attrs['expiry_date(4i)'] || 0).to_i,
      (attrs['expiry_date(5i)'] || 0).to_i
    )
  rescue ArgumentError
    nil
  end

  # ---- the list's deposit totals and rows ------------------------------
  # Per voucher on the page:
  #   @sale_other_payment_credit_sum_by_psd_id  the deposits' sum
  #   @add_deposit_ledgers_by_psd_id            the rows for the accordion
  # plus the footer's grand totals.
  def load_taxi_sale_other_payment_index_data!
    rows = @model_listing.to_a
    @sale_other_payment_credit_sum_by_psd_id = {}
    @add_deposit_ledgers_by_psd_id           = {}
    @total_bil            = rows.sum { |s| s.total_bill.to_f }
    @total_am             = rows.sum { |s| s.amount.to_f }
    @total_dis            = rows.sum { |s| s.discount_price.to_f }
    @total_sale_other_pay = 0.0
    return unless rows.any? && deposits_enabled?

    model = deposit_model
    page_ids = rows.map(&:id).uniq
    @sale_other_payment_credit_sum_by_psd_id = model.deposit_totals_for(page_ids)
    @add_deposit_ledgers_by_psd_id =
      LedgerBook.where(model.deposit_key => page_ids).order(:created_at).group_by(&model.deposit_key.to_sym)
    @total_sale_other_pay = @sale_other_payment_credit_sum_by_psd_id.values.sum.to_f
  end

  # ---- the edit form's deposit rows ------------------------------------
  def prepare_taxi_sale_other_payment_ledgers_for_form
    @show_taxi_sale_other_payments_editor = false
    return unless deposits_enabled? && @model_object&.persisted? && @model_object.kind.to_s == 'Sale'

    @show_taxi_sale_other_payments_editor = true
    @taxi_sale_other_payment_ledgers = @model_object.deposit_ledger_books.order(:created_at).to_a
    @taxi_sale_other_payment_credits_sum = @taxi_sale_other_payment_ledgers.sum { |lb| lb.credit.to_f }
  end

  def apply_taxi_sale_other_ledger_updates_and_resync_amount!
    return unless @show_taxi_sale_other_payments_editor

    rows = normalize_taxi_sale_other_ledger_param
    apply_taxi_sale_other_ledger_update_rows!(rows) if rows.any?
    @model_object.reload
  end

  def normalize_taxi_sale_other_ledger_param
    nested = params[:taxi_sale_other_ledgers]
    return [] if nested.blank?

    h = nested.respond_to?(:to_unsafe_h) ? nested.to_unsafe_h : nested
    return [] unless h.is_a?(Hash)

    h.sort_by { |k, _| k.to_s.to_i }.filter_map do |_idx, attrs|
      next unless attrs.is_a?(Hash) || attrs.is_a?(ActionController::Parameters)

      raw = attrs.respond_to?(:to_unsafe_h) ? attrs.to_unsafe_h : attrs.stringify_keys
      id = raw['id'].presence || raw[:id].presence
      next if id.blank?

      raw.stringify_keys.slice('id', 'debit', 'credit', 'sys_user_id', 'account_id')
    end
  end

  def apply_taxi_sale_other_ledger_update_rows!(rows)
    company_type = current_user.superAdmin.company_type
    by_id = @model_object.deposit_ledger_books.index_by(&:id)
    affected_users = []
    affected_accounts = []

    rows.each do |row|
      lb = by_id[row['id'].to_i]
      next unless lb

      affected_users << lb.sys_user_id if lb.sys_user_id
      affected_accounts << lb.account_id if lb.account_id

      uid = row['sys_user_id'].presence&.to_i
      aid = row['account_id'].presence&.to_i
      lb.sys_user_id = uid if uid&.positive?
      lb.account_id  = aid if aid&.positive?

      debit_val  = row['debit'].to_s.presence&.to_f
      credit_val = row['credit'].to_s.presence&.to_f
      lb.debit  = debit_val && debit_val.positive? ? debit_val : nil
      lb.credit = credit_val && credit_val.positive? ? credit_val : nil
      lb.save!

      affected_users << lb.sys_user_id if lb.sys_user_id
      affected_accounts << lb.account_id if lb.account_id
    end

    affected_users.compact.uniq.each do |sid|
      next if sid.to_i <= 0

      LedgerBook.recalculate_running_balances_for_sys_user!(sid)
      UserLedgerBookJob.perform_later(company_type, sid) if defined?(UserLedgerBookJob)
    end

    affected_accounts.compact.uniq.each do |accid|
      next if accid.to_i <= 0

      AccountPaymentJob.perform_later(company_type, accid) if defined?(AccountPaymentJob)
    end
  end
end
