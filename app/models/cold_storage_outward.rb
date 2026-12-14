# Storage issue: goods released from a room/rack ("Outward with Racking").
# Was `purchase_sale_details` with transaction_type OutWard.
class ColdStorageOutward < ApplicationRecord
  include InwardOutwardDocument

  # Rent is charged per started period. Jari-Booti and dry fruit bill monthly;
  # everything else bills per fortnight.
  MONTHLY_ITEM_CODES = %w[Jari-Booti Dry-Fruit].freeze
  MONTHLY_PERIOD_DAYS = 30
  FORTNIGHTLY_PERIOD_DAYS = 15
  DEFAULT_MAZDOORI_RATE = 15

  # Per-crate loading rate, superseded by pos_setting.extra_settings['in_mzdoori'].
  MAZDOORI_RATE_TIERS = [
    [Date.new(2024, 8, 10), 21],
    [Date.new(2023, 8, 1), 18]
  ].freeze

  belongs_to :order_outward, optional: true
  belongs_to :staff, optional: true
  has_many :salary_details, foreign_key: :cold_storage_outward_id, inverse_of: false, dependent: :destroy

  enum status: %i[Clear Order UnClear]
  enum with_gst: %i[false true]

  after_save :sync_loader_wages
  after_save :recalculate_rent!

  # Goods released: the customer pays, money comes into the account.
  def account_direction
    :credit
  end

  def ledger_entry_sides
    { debit: amount.to_f, credit: bill_amount }
  end

  def items_quantity
    line_items.sum(:quantity).to_f
  end

  def items_stock
    line_items.sum(:stock_qty).to_f
  end

  def rent_total
    line_items.sum(:total_pandri_bill).to_f
  end

  def staff_full_name
    staff&.full_name
  end

  # Prices the storage rent for every line, and back-fills the matching inward
  # receipt with the period it was stored for. Was
  # ColdStorageOutwardsController#set_penalty_pandri.
  def recalculate_rent!
    outward_date = created_at&.to_date
    return if outward_date.blank?

    line_items.includes(product: :item_type).each do |item|
      if monthly_billing?(item)
        charge_monthly(item, outward_date)
      else
        charge_fortnightly(item, outward_date)
      end
    end
  end

  private

  def monthly_billing?(item)
    MONTHLY_ITEM_CODES.include?(item.product&.item_type&.code)
  end

  def matching_inward_item(item)
    ColdStorageInwardItem.find_by(
      product_id: item.product_id, marka: item.marka, challan_no: item.challan_no
    )
  end

  # Monthly goods: the whole storage period is billed at the outward date, and
  # the outward line records the receipt's original quantity alongside the days.
  def charge_monthly(item, outward_date)
    inward_item = matching_inward_item(item)
    return if inward_item.blank? || item.closed_date.blank? || item.inward_date.blank?

    period = storage_period(inward_item, outward_date, MONTHLY_PERIOD_DAYS)
    return if period.blank?

    bill = item.rent_pandri.to_f * inward_item.stock_qty.to_f * period[:periods]

    inward_item.update(
      rent_pandri: item.rent_pandri.to_f, panelty_pandri: period[:periods],
      total_pandri_bill: bill, closed_date: outward_date, inward_date: period[:from],
      total_mazdoori: mazdoori_for(inward_item, outward_date),
      billing_months: period[:months], billing_days: period[:days]
    )
    item.update(panelty_pandri: period[:periods], total_pandri_bill: bill,
                billing_days: period[:days], total_qty: inward_item.stock_qty)
  end

  # Everything else: the outward line is billed from its own closed_date, and
  # the inward receipt is separately priced up to that same date.
  def charge_fortnightly(item, outward_date)
    if item.closed_date.present?
      periods = periods_between(item.closed_date.to_date, outward_date, FORTNIGHTLY_PERIOD_DAYS)
      item.update(panelty_pandri: periods[:periods],
                  total_pandri_bill: item.rent_pandri.to_f * item.stock_qty.to_f * periods[:periods])
    end

    inward_item = matching_inward_item(item)
    return if inward_item.blank? || item.closed_date.blank? || item.inward_date.blank?

    period = storage_period(inward_item, item.closed_date.to_date, FORTNIGHTLY_PERIOD_DAYS)
    return if period.blank?

    inward_item.update(
      rent_pandri: item.rent_pandri.to_f, panelty_pandri: period[:periods],
      total_pandri_bill: item.rent_pandri.to_f * inward_item.stock_qty.to_f * period[:periods],
      closed_date: item.closed_date.to_date, inward_date: period[:from],
      total_mazdoori: mazdoori_for(inward_item, outward_date)
    )
  end

  # Days in store counted inclusively from the receipt date, converted to
  # started billing periods.
  def storage_period(inward_item, closing_date, period_days)
    from = inward_item.cold_storage_inward&.created_at&.to_date
    return if from.blank?

    months = ((closing_date.year - from.year) * 12) + closing_date.month - from.month
    days = closing_date.day - (from.day - 1)
    total_days = (months * 30) + days
    { from: from, months: months, days: total_days,
      periods: [(total_days.to_f / period_days).ceil, 0].max }
  end

  def periods_between(from, to, period_days)
    months = ((to.year - from.year) * 12) + to.month - from.month
    total_days = (months * 30) + (to.day - from.day)
    { days: total_days, periods: [(total_days.to_f / period_days).ceil, 0].max }
  end

  def mazdoori_for(inward_item, outward_date)
    mazdoori_rate(outward_date) * inward_item.quantity.to_f
  end

  def mazdoori_rate(outward_date)
    configured = PosSetting.first&.extra_settings&.dig('in_mzdoori')
    if configured.present?
      rate = DEFAULT_MAZDOORI_RATE
      configured.each { |from, value| rate = value if outward_date >= DateTime.parse(from) }
      return rate
    end

    tier = MAZDOORI_RATE_TIERS.find { |from, _| outward_date >= from }
    tier ? tier.last : DEFAULT_MAZDOORI_RATE
  end

  def sync_loader_wages
    return if staff.blank?

    wages = carriage.to_f + loading.to_f
    previous = salary_details.sum(:amount).to_f
    delta = wages - previous
    if delta.nonzero?
      staff.update!(wage_debit: staff.wage_debit.to_f + delta, balance: staff.balance.to_f + delta)
    end

    carriage_line, loading_line = salary_details.order(:id).to_a
    upsert_wage_line(carriage_line, 'Carriage', carriage.to_f, staff.balance.to_f - loading.to_f,
                     quantity: items_quantity)
    upsert_wage_line(loading_line, 'Loading', loading.to_f, staff.balance.to_f)
  end

  def upsert_wage_line(line, label, amount, total_balance, quantity: nil)
    attributes = { staff_id: staff_id, amount: amount, comment: label,
                   total_balance: total_balance, created_at: created_at }
    attributes[:quantity] = quantity if quantity
    line ? line.update(attributes) : salary_details.create(attributes)
  end
end
