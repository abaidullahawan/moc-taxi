# frozen_string_literal: true

# Warranties In: one row per serial that came in -- bought from a supplier, or
# taken back from a customer on a sale return or a customer-side Damage /
# Settlement -- each linked to its serial_numbers row. See WarrantySerial.
class WarrantyIn < ApplicationRecord
  self.table_name = 'warranties_in'
  include WarrantySerial

  belongs_to :purchase, optional: true
  belongs_to :sale, optional: true
  belongs_to :sale_return, optional: true

  # The side whose standings this page shows: those of the serials bought.
  def self.side
    'purchase'
  end

  def self.movement
    'in'
  end
end
