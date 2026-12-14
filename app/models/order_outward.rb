# Gate pass for goods leaving the cold store ("Outward without Racking").
# Was `orders` with transaction_type Outward.
class OrderOutward < ApplicationRecord
  include InwardOutwardDocument

  belongs_to :staff, optional: true
  has_many :cold_storage_outwards, dependent: :nullify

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

  def items_summary
    line_items.map do |item|
      [item.product&.title || item.item&.title, item.quantity,
       item.marka, item.builty_no, item.vehicle_no, item.challan_no]
    end
  end
end
