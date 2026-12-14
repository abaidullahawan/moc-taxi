# frozen_string_literal: true

# Serials taken out of stock, or put in, without an invoice -- what a serial
# stock-take (SerialStockTake) saves for one product:
#
#   WriteOff      serials the system holds in stock that are not on the shelf:
#                 they left with no record (a sale saved without its serials,
#                 a hand edit of the stock), so they come out
#   OpeningStock  serials on the shelf the system never had -- stock that came
#                 in with no invoice (opening stock, a hand edit) -- so they go
#                 in
#
# Its serials are a product_warranties row, as an invoice's are
# (serial_adjustment_id), so they reach serial_numbers and the Warranties In /
# Out pages and count in SerialStock like an outward or an inward. It moves no
# stock: it has no lines.
#
# One stock-take of a product saves up to one of each kind under one batch,
# with what it kept on the shelf and the serials it put on that product's
# sales that had too few (filled), so its Undo takes all of it back.
class SerialAdjustment < ApplicationRecord
  acts_as_paranoid
  has_paper_trail ignore: [:updated_at]

  KINDS = %w[WriteOff OpeningStock].freeze
  LABELS = { 'WriteOff' => 'Written off', 'OpeningStock' => 'Added to stock' }.freeze

  belongs_to :product, -> { with_deleted }
  has_many :product_warranties, dependent: :destroy
  # The branch whose shelf was counted (Branch).
  include VoucherBranch

  validates :kind, inclusion: { in: KINDS }

  scope :in_batch, ->(batch) { where(batch: batch) }

  # The other voucher kinds name their party here; an adjustment has none
  # (WarrantySerials copies it onto each serial row).
  def sys_user_id
    nil
  end

  def label
    LABELS.fetch(kind, kind)
  end

  def write_off?
    kind == 'WriteOff'
  end

  # The serials it took out or put in, one per line as entered.
  def serial_titles
    product_warranties.flat_map(&:serial_titles)
  end

  def kept_list
    WarrantySerials.serial_lines(kept)
  end

  # [{ 'sale_id', 'warranty_id', 'created', 'serials' => [...] }] -- the serials
  # this stock-take put on sales that had fewer than their units.
  def filled_list
    filled.present? ? JSON.parse(filled) : []
  rescue JSON::ParserError
    []
  end
end
