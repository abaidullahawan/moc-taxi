# frozen_string_literal: true

# Sale "Add Deposit" ledger rows (ledger_books.sale_other_payment = purchase_sale_detail id).
module SaleOtherPaymentsForPurchaseSale
  extend ActiveSupport::Concern

  included do
    before_action :prepare_sale_other_payment_ledgers_for_form,
                  only: %i[edit update],
                  if: :purchase_sale_details_controller?
    before_action :load_sale_other_payments_for_pdf,
                  only: [:show],
                  if: :purchase_sale_details_controller?
    after_action :apply_sale_other_ledger_updates_after_update,
                 only: [:update],
                 if: :purchase_sale_details_controller?
    helper_method :sale_other_payment_ledger_amount
  end

  # Paid amount on an Add Deposit ledger row (credit or debit depending on customer type).
  def sale_other_payment_ledger_amount(lb, purchase_sale_detail = nil)
    psd = purchase_sale_detail || @purchase_sale_detail
    user_group = psd&.sys_user&.user_group.to_s
    if user_group == 'Supplier'
      lb.debit.to_f.positive? ? lb.debit.to_f : lb.credit.to_f
    else
      lb.credit.to_f.positive? ? lb.credit.to_f : lb.debit.to_f
    end
  end

  private

  def purchase_sale_details_controller?
    n = self.class.name
    n == 'PurchaseSaleDetailsController' || n.end_with?('::PurchaseSaleDetailsController')
  end

  def sale_other_payments_enabled?
    LedgerBook.column_names.include?('sale_other_payment')
  end

  def sale_purchase_sale_details_index?
    return true if params[:sale].present?
    return true if defined?(@transaction_type_logs) && @transaction_type_logs.to_s == 'Sale'

    false
  end

  def populate_sale_other_payment_index_vars_if_sale_list!(page_records, filter_psd_ids)
    return unless sale_purchase_sale_details_index?

    page_psd_ids = purchase_sale_detail_ids_from(page_records)
    populate_sale_other_payment_index_vars!(page_psd_ids, filter_psd_ids)
  end

  # ActiveRecord::Relation has #ids; Kaminari array pages and plain Arrays do not.
  def purchase_sale_detail_ids_from(collection)
    return [] if collection.blank?

    if collection.is_a?(ActiveRecord::Relation)
      if collection.klass == PurchaseSaleItem
        collection.reorder(nil).distinct.pluck(:purchase_sale_detail_id)
      else
        collection.ids
      end
    else
      arr = Array(collection)
      if arr.first.is_a?(PurchaseSaleItem)
        arr.map(&:purchase_sale_detail_id).uniq
      else
        arr.map(&:id).uniq
      end
    end
  end

  def populate_sale_other_payment_index_vars!(page_psd_ids, filter_psd_ids)
    page_psd_ids = Array(page_psd_ids).map(&:to_i).uniq
    filter_psd_ids = Array(filter_psd_ids).map(&:to_i).uniq

    unless sale_other_payments_enabled?
      @sale_other_payment_credit_sum_by_psd_id = {}
      @add_deposit_ledgers_by_psd_id = {}
      @total_sale_other_pay = 0.0
      sync_sale_other_payment_legacy_ivars!
      return
    end

    page_ledgers =
      if page_psd_ids.any?
        sale_other_payment_ledgers_scope(page_psd_ids).order(:created_at).to_a
      else
        []
      end

    psds_by_id = PurchaseSaleDetail.where(id: page_psd_ids).includes(:sys_user).index_by(&:id)

    @sale_other_payment_credit_sum_by_psd_id = Hash.new(0.0)
    page_ledgers.each do |lb|
      psd_id = sale_other_payment_psd_id_for(lb)
      next unless page_psd_ids.include?(psd_id)

      @sale_other_payment_credit_sum_by_psd_id[psd_id] +=
        sale_other_payment_ledger_amount(lb, psds_by_id[psd_id])
    end

    @add_deposit_ledgers_by_psd_id =
      page_ledgers.group_by { |lb| sale_other_payment_psd_id_for(lb) }

    filter_ledgers =
      if filter_psd_ids.any?
        sale_other_payment_ledgers_scope(filter_psd_ids).to_a
      else
        []
      end
    filter_psds_by_id = PurchaseSaleDetail.where(id: filter_psd_ids).includes(:sys_user).index_by(&:id)

    @total_sale_other_pay = filter_ledgers.sum do |lb|
      psd_id = sale_other_payment_psd_id_for(lb)
      sale_other_payment_ledger_amount(lb, filter_psds_by_id[psd_id])
    end

    sync_sale_other_payment_legacy_ivars!
  end

  def load_sale_other_payments_for_pdf
    @sale_other_payment_ledgers = []
    @sale_other_payment_credits_sum = 0.0
    sync_sale_other_payment_legacy_ivars!

    return unless sale_other_payments_enabled?
    return unless @purchase_sale_detail&.transaction_type == 'Sale'

    @sale_other_payment_ledgers =
      sale_other_payment_ledgers_scope(@purchase_sale_detail.id)
        .includes(:sys_user, :account)
        .order(:created_at)
        .to_a
    @sale_other_payment_credits_sum =
      @sale_other_payment_ledgers.sum { |lb| sale_other_payment_ledger_amount(lb) }

    sync_sale_other_payment_legacy_ivars!
  end

  def sale_other_payment_ledgers_scope(psd_ids)
    ids = Array(psd_ids).map(&:to_i).uniq
    return LedgerBook.none if ids.empty?

    LedgerBook.where(
      'sale_other_payment IN (:ids) OR (purchase_sale_detail_id IN (:ids) AND COALESCE(sale_other_payment, 0) <> 0)',
      ids: ids
    )
  end

  def sale_other_payment_psd_id_for(lb)
    tagged = lb.sale_other_payment.to_i
    return tagged if tagged.positive?

    lb.purchase_sale_detail_id.to_i
  end

  def prepare_sale_other_payment_ledgers_for_form
    @show_sale_other_payments_editor = false
    @show_taxi_sale_other_payments_editor = false

    return unless sale_other_payments_enabled?
    return unless @purchase_sale_detail&.persisted?
    return unless @purchase_sale_detail.transaction_type == 'Sale'
    return unless product_sale_edit_context?

    @show_sale_other_payments_editor = true
    @show_taxi_sale_other_payments_editor = true
    load_sale_other_payments_for_pdf
  end

  def product_sale_edit_context?
    return true if params[:product].present?

    @purchase_sale_detail.purchase_sale_items.where.not(product_id: nil).exists?
  end

  def apply_sale_other_ledger_updates_after_update
    return unless request.put? || request.patch?
    return unless @purchase_sale_detail&.persisted?
    return unless @purchase_sale_detail.transaction_type == 'Sale'
    return if @purchase_sale_detail.errors.any?

    apply_sale_other_ledger_updates_and_resync_amount! if @show_sale_other_payments_editor
  end

  def apply_sale_other_ledger_updates_and_resync_amount!
    return unless @show_sale_other_payments_editor

    ActiveRecord::Base.transaction do
      rows = normalize_sale_other_ledger_param
      apply_sale_other_ledger_update_rows!(rows) if rows.any?
    end
    @purchase_sale_detail.reload
  end

  def normalize_sale_other_ledger_param
    nested = params[:sale_other_ledgers].presence || params[:taxi_sale_other_ledgers]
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

  def apply_sale_other_ledger_update_rows!(rows)
    psd_id = @purchase_sale_detail.id
    ct = current_user.superAdmin.company_type
    affected_users = []
    affected_accounts = []

    rows.each do |row|
      lid = row['id'].to_i
      next if lid <= 0

      lb = sale_other_payment_ledgers_scope(psd_id).find_by(id: lid)
      next unless lb

      affected_users << lb.sys_user_id if lb.sys_user_id
      affected_accounts << lb.account_id if lb.account_id

      uid = row['sys_user_id'].presence&.to_i
      aid = row['account_id'].presence&.to_i
      lb.sys_user_id = uid if uid&.positive?

      lb.account_id = aid if aid&.positive?

      debit_val = row['debit'].to_s.presence&.to_f
      credit_val = row['credit'].to_s.presence&.to_f

      lb.debit = debit_val && debit_val.positive? ? debit_val : nil
      lb.credit = credit_val && credit_val.positive? ? credit_val : nil

      lb.save!

      affected_users << lb.sys_user_id if lb.sys_user_id
      affected_accounts << lb.account_id if lb.account_id
    end

    affected_users.compact.uniq.each do |sid|
      next if sid.to_i <= 0

      LedgerBook.recalculate_running_balances_for_sys_user!(sid)
      UserLedgerBookJob.perform_later(ct, sid)
    end

    affected_accounts.compact.uniq.each do |accid|
      next if accid.to_i <= 0

      AccountPaymentJob.perform_later(ct, accid)
    end
  end

  def sync_sale_other_payment_legacy_ivars!
    @taxi_sale_other_payment_ledgers = @sale_other_payment_ledgers || []
    @taxi_sale_other_payment_credits_sum = @sale_other_payment_credits_sum || 0.0
  end
end
