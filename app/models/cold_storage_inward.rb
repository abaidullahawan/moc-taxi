# Storage receipt: goods accepted into a room/rack ("Inward with Racking").
# Was `purchase_sale_details` with transaction_type InWard.
class ColdStorageInward < ApplicationRecord
  include InwardOutwardDocument

  belongs_to :order_inward, optional: true
  belongs_to :staff, optional: true
  has_many :salary_details, foreign_key: :cold_storage_inward_id, inverse_of: false, dependent: :destroy

  enum status: %i[Clear Order UnClear]
  enum with_gst: %i[false true]

  after_save :sync_loader_wages

  # Goods received: money goes out of the account to the party.
  def account_direction
    :debit
  end

  def ledger_entry_sides
    { debit: amount.to_f, credit: 0.0 }
  end

  def items_quantity
    line_items.sum(:quantity).to_f
  end

  def items_stock
    line_items.sum(:stock_qty).to_f
  end

  def staff_full_name
    staff&.full_name
  end

  private

  # Carriage + loading are owed to the loading crew, tracked as two salary lines
  # against the staff member. Was ~20 lines duplicated across the create and
  # update branches of ColdStorageInwardsController.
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
