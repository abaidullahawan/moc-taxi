# frozen_string_literal: true

# Warranties Out: one row per serial that went out -- sold to a customer, or
# sent back to a supplier on a purchase return or a supplier-side Damage /
# Settlement -- each linked to its serial_numbers row. See WarrantySerial.
class WarrantyOut < ApplicationRecord
  self.table_name = 'warranties_out'
  include WarrantySerial

  belongs_to :sale, optional: true
  belongs_to :purchase, optional: true
  belongs_to :purchase_return, optional: true

  # The side whose standings this page shows: those of the serials sold.
  def self.side
    'sale'
  end

  def self.movement
    'out'
  end
end
