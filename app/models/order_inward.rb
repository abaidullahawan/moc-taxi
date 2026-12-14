# Gate entry for goods arriving at the cold store ("Inward without Racking").
# Was `orders` with transaction_type Inward.
class OrderInward < ApplicationRecord
  include InwardOutwardDocument

  belongs_to :staff, optional: true
  has_many :cold_storage_inwards, dependent: :nullify

  enum status: %i[Clear Order UnClear UnPrint Printed Cancel Pending]
  enum with_gst: %i[false true]

  def account_direction
    :credit
  end

  def ledger_entry_sides
    { debit: 0.0, credit: amount.to_f }
  end

  def ledger_comment_prefix
    'Booking'
  end

  def items_quantity
    line_items.sum(:quantity).to_f
  end

  # [title, quantity, marka, builty_no, vehicle_no, challan_no] per line, for
  # the list/PDF views.
  def items_summary
    line_items.map do |item|
      [item.product&.title || item.item&.title, item.quantity,
       item.marka, item.builty_no, item.vehicle_no, item.challan_no]
    end
  end
end
